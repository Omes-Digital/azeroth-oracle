// Run by privacy.test.ts in a child process: one full fake-transport ask (tool round, missing cost, a failing
// generation lookup whose error text echoes the key) and then a provider error that echoes the key. It writes nothing
// of its own; the parent asserts that stdout holds only the final marker and stderr nothing.
import { answer } from "../src/agent.ts";
import { chatFixture, makeEnv, reply, SNAPSHOT, TEST_KEY } from "./harness.ts";
import { rmrf } from "./support.ts";

const e = makeEnv({});
try {
  e.fake.chat.push(chatFixture("chat-tool-call.json"), chatFixture("chat-no-cost.json"));
  e.fake.generation.push(reply({ error: { message: `lookup failed for ${TEST_KEY}` } }, 500));
  await answer({ question: `my key is ${TEST_KEY}`, snapshot: SNAPSHOT }, e.deps);
  e.fake.chat.length = 0;
  e.fake.chat.push(reply({ error: { message: `rejected ${TEST_KEY}` } }, 401));
  await answer({ question: "again", snapshot: SNAPSHOT }, e.deps).catch(() => {});
} finally {
  rmrf(e.dir);
}
process.stdout.write("done\n");
