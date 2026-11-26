// Entry point (contract 12): `node companion/src/main.ts [--open]` from the repository root. Loads the config, starts
// the local server, watches SavedVariables for questions asked in the game, and prints the local address once and
// where its log and ledger are kept. `--open` also shows the page in the default browser (the packaged launchers
// pass it). Nothing secret is ever printed: not the key, not the per-run token.

import { spawn } from "node:child_process";
import { createAgentDeps } from "./agent.ts";
import { loadConfig, ConfigError } from "./config.ts";
import { PendingQueue } from "./inbox.ts";
import { checkWowDir, openerCommand, platformInfo } from "./platform.ts";
import { PriceFeed } from "./pricefeed.ts";
import { cardsToHtml } from "./render.ts";
import { watch } from "./savedvars.ts";
import type { Entries } from "./savedvars.ts";
import { startServer } from "./server.ts";

async function main(): Promise<number> {
  let cfg;
  try {
    cfg = loadConfig();
  } catch (e) {
    process.stderr.write(`Cannot start: ${e instanceof ConfigError ? e.message : "the configuration could not be read."}\n`);
    return 1;
  }
  const deps = await createAgentDeps(cfg, { tolerateListingFailure: true });
  const queue = new PendingQueue({ agent: deps, cfg, renderHtml: cardsToHtml });
  let entries: Entries | null = null;
  let stopWatch: (() => void) | null = null;
  // TradeSkillMaster's public price files (12.9). Off until the player chooses a region and a realm type on the
  // page: until then a look asks for nothing and writes nothing.
  const feed = deps.tsm ? new PriceFeed({ cfg, tsm: deps.tsm, getEntries: () => entries }) : null;
  let factionsSeen = false;
  const startWatch = (): void => {
    stopWatch?.();
    stopWatch = null;
    if (cfg.wowDir && checkWowDir(cfg.wowDir).ok) {
      stopWatch = watch(cfg.wowDir, (e) => {
        entries = e;
        queue.onEntries(e);
        // the first characters seen tell which faction's file to fetch; after that the timer does the looking
        if (!factionsSeen && Object.keys(e.snapshots).length > 0) {
          factionsSeen = true;
          void feed?.run();
        }
      });
    }
  };

  let server;
  try {
    server = await startServer(cfg, deps, {
      queue,
      getEntries: () => entries,
      onWowDir: () => {
        startWatch();
        void feed?.run();
      },
      onPriceFiles: () => void feed?.run(),
    });
  } catch (e) {
    const code = (e as NodeJS.ErrnoException).code;
    process.stderr.write(
      code === "EADDRINUSE"
        ? `Port ${cfg.port} is already in use. Is the helper already running? Set ORACLE_PORT to use another port.\n`
        : `Cannot start the server: ${code ?? "error"}.\n`,
    );
    return 1;
  }
  startWatch();
  feed?.start();
  const address = `http://127.0.0.1:${server.port}`;
  process.stdout.write(`Azeroth Oracle helper is running. Open ${address} in your browser. Press Ctrl+C to stop.\n`);
  process.stdout.write(`Its request log and spend ledger are kept in ${cfg.dataDir}\n`);
  if (process.argv.includes("--open")) {
    // best effort: a machine without a browser opener still has the address printed above
    const opener = openerCommand(platformInfo(), address);
    if (opener) {
      try {
        const child = spawn(opener.cmd, opener.args, { stdio: "ignore", detached: true, windowsHide: true });
        child.on("error", () => {});
        child.unref();
      } catch {
        // nothing to do
      }
    }
  }

  await new Promise<void>((resolve) => {
    const stop = (): void => resolve();
    process.once("SIGINT", stop);
    process.once("SIGTERM", stop);
  });
  stopWatch?.();
  feed?.stop();
  await server.close();
  return 0;
}

process.exitCode = await main();
