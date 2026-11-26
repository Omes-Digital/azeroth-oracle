// The price feed (contract 12.9): keeps TradeSkillMaster's public price files and the game's copy of them current
// while the helper runs. It decides nothing about the data: `tsmdata.ts` holds every rule about when a file may be
// asked for, and `pricefile.ts` every rule about what is written into the game folder. With the feature off a run
// asks for nothing, and writes only to take prices away: a price file the helper wrote goes back to the stub.

import { syncPriceFile } from "./pricefile.ts";
import type { SyncResult } from "./pricefile.ts";
import type { PlatformInfo } from "./platform.ts";
import type { Entries } from "./savedvars.ts";
import { seenFactions } from "./tsmdata.ts";
import type { TsmData } from "./tsmdata.ts";

/** How often a running helper looks whether a file is due. A look costs nothing; a request is made only when due. */
export const FEED_INTERVAL_MS = 10 * 60_000;

export interface PriceFeedDeps {
  cfg: { wowDir: string | null; priceFileInGitTree?: boolean };
  tsm: TsmData;
  /** The latest SavedVariables entries: the factions of the characters seen in the last 30 days come from them. */
  getEntries: () => Entries | null;
  platform?: PlatformInfo;
  /** Epoch milliseconds; default `Date.now`. */
  now?: () => number;
  log?: (reason: string) => void;
}

export class PriceFeed {
  private deps: PriceFeedDeps;
  private timer: ReturnType<typeof setInterval> | null = null;
  private chain: Promise<unknown> = Promise.resolve();

  constructor(deps: PriceFeedDeps) {
    this.deps = deps;
  }

  /**
   * One look: fetches the files that are due for the factions seen, then brings `PublicPrices.lua` in step with
   * the data held for those factions (a new file, the stub an addon update put back, a part of a faction that is
   * no longer fetched). With the feature off, at the start as much as when the player turns it off, a file the
   * helper wrote goes back to the stub. Runs one after another; never throws.
   */
  run(): Promise<SyncResult> {
    const job = this.chain.then(async (): Promise<SyncResult> => {
      const { tsm } = this.deps;
      const sync = { cfg: this.deps.cfg, tsm, platform: this.deps.platform, log: this.deps.log };
      try {
        if (!tsm.enabled()) return await syncPriceFile(sync);
        const nowSec = Math.floor((this.deps.now ?? Date.now)() / 1000);
        const entries = this.deps.getEntries();
        const factions = seenFactions(entries, nowSec);
        await tsm.refresh(factions);
        // before the game's saved data was read once nobody knows which factions are played: no part is taken away
        return await syncPriceFile(sync, entries ? { factions } : {});
      } catch {
        return "failed";
      }
    });
    this.chain = job.catch(() => undefined);
    return job;
  }

  /** Looks now and then every ten minutes. The timer does not keep the process alive. */
  start(): void {
    if (this.timer) return;
    this.timer = setInterval(() => void this.run(), FEED_INTERVAL_MS);
    this.timer.unref();
    void this.run();
  }

  stop(): void {
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
  }
}
