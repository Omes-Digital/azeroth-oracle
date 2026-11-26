// The thread of a topic (contract 9.8): the player's earlier questions in the game and the text of their answers,
// sent with a follow-up question so the model reads it in context. The game keeps six turns and sends four.

import { validateThread } from "./schema.ts";

export interface Turn {
  question: string;
  answer: string;
}

/** Turns a question takes along at most. */
export const MAX_THREAD = 4;

/** A thread that does not validate; `path` is the first issue's path inside it ("" for the thread itself). */
export class ThreadError extends Error {
  readonly path: string;
  constructor(path: string) {
    super("A turn of the thread is not valid.");
    this.name = "ThreadError";
    this.path = path;
  }
}

/**
 * The newest `MAX_THREAD` turns of `v`, checked against the ask schema's thread; `undefined` for none (absent, null
 * or empty). Throws `ThreadError` for anything else that does not validate.
 */
export function threadOf(v: unknown): Turn[] | undefined {
  if (v === undefined || v === null) return undefined;
  if (!Array.isArray(v)) throw new ThreadError("");
  if (v.length === 0) return undefined;
  const newest = v.slice(-MAX_THREAD);
  const issues = validateThread(newest);
  if (issues.length > 0) throw new ThreadError(issues[0].path);
  return newest.map((t: Turn) => ({ question: t.question, answer: t.answer }));
}

/** The chat messages of a thread, oldest first: each question as the user's, each answer as the assistant's. */
export function threadMessages(thread: Turn[] | undefined): Array<{ role: "user" | "assistant"; content: string }> {
  return (thread ?? []).flatMap((t) => [
    { role: "user" as const, content: t.question },
    { role: "assistant" as const, content: t.answer },
  ]);
}
