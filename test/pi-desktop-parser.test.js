"use strict";

// PI-Desktop (Electron desktop harness) transcripts live in their own flat
// store — ~/.pi-desktop/sessions/<session>.jsonl — and carry usage on
// message.meta.usage instead of pi's message.usage. These tests pin the
// mapping, the dedupe on rerun, and the cost the dashboard derives from it.

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const {
  parsePiDesktopIncremental,
  resolvePiDesktopHome,
  resolvePiDesktopSessionsDir,
  resolvePiDesktopSessionFiles,
  PI_DESKTOP_SOURCE,
} = require("../src/lib/rollout");
const { computeRowCost, getRowPricing } = require("../src/lib/pricing");

function sessionHeader(sessionId = "sess-1") {
  return JSON.stringify({
    type: "session",
    createdAt: "2026-12-26T08:27:53.196Z",
    schema: 2,
    sessionId,
  });
}

function assistantUsage({
  id,
  createdAt = "2026-12-26T08:27:57.445Z",
  model = "deepseek/deepseek-v4.1-flash",
  inputTokens = 0,
  outputTokens = 0,
  cacheReadTokens = 0,
  cacheWriteTokens = 0,
  reasoningTokens = 0,
  totalTokens = inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens,
  meta = {},
} = {}) {
  return JSON.stringify({
    type: "message",
    blocks: [{ type: "text", text: "ok" }],
    createdAt,
    id,
    meta: {
      modelId: model,
      providerId: "7475fc05-5216-43e7-aa4f-c032775156e6",
      status: "complete",
      usage: {
        aggregation: "operation",
        cacheReadTokens,
        cacheWriteTokens,
        inputTokens,
        outputTokens,
        reasoningTokens,
        totalTokens,
        modelId: model,
        // The app's own estimate. TokenTracker prices the row itself.
        costStatus: "estimated",
        cost: { total: 999 },
      },
      ...meta,
    },
    role: "assistant",
  });
}

function fixture(t, files) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "tt-pi-desktop-"));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  const sessionsDir = path.join(home, ".pi-desktop", "sessions");
  fs.mkdirSync(sessionsDir, { recursive: true });
  for (const [name, content] of Object.entries(files)) {
    fs.writeFileSync(path.join(sessionsDir, name), content);
  }
  const queuePath = path.join(home, "queue.jsonl");
  const cursors = {};
  const env = { HOME: home, TOKENTRACKER_PI_DESKTOP_HOME: "" };
  const parse = () =>
    parsePiDesktopIncremental({
      sessionFiles: resolvePiDesktopSessionFiles(env),
      cursors,
      queuePath,
      env,
    });
  const rows = () =>
    fs.existsSync(queuePath)
      ? fs.readFileSync(queuePath, "utf8").trim().split("\n").filter(Boolean).map(JSON.parse)
      : [];
  return { home, sessionsDir, queuePath, cursors, env, parse, rows };
}

test("resolvePiDesktopSessionFiles reads the flat store and honors the directory override", (t) => {
  const { home, sessionsDir } = fixture(t, {
    "session-a.jsonl": sessionHeader("a") + "\n",
    "session-a.jsonl.layout": "{}",
    "notes.txt": "not a transcript",
  });

  assert.equal(resolvePiDesktopHome({ HOME: home }), path.join(home, ".pi-desktop"));
  assert.equal(
    resolvePiDesktopSessionsDir({ HOME: home }),
    path.join(home, ".pi-desktop", "sessions"),
  );
  const files = resolvePiDesktopSessionFiles({ HOME: home });
  assert.deepEqual(files, [path.join(sessionsDir, "session-a.jsonl")]);

  const overrideDir = path.join(home, "other-pi-desktop");
  fs.mkdirSync(path.join(overrideDir, "sessions"), { recursive: true });
  fs.writeFileSync(path.join(overrideDir, "sessions", "custom.jsonl"), sessionHeader("c") + "\n");
  assert.deepEqual(
    resolvePiDesktopSessionFiles({ HOME: home, TOKENTRACKER_PI_DESKTOP_HOME: overrideDir }),
    [path.join(overrideDir, "sessions", "custom.jsonl")],
  );
  assert.deepEqual(resolvePiDesktopSessionFiles({ HOME: path.join(home, "nohome") }), []);
});

test("meta.usage maps onto a pi-desktop queue row with the pi usage contract", async (t) => {
  const { parse, rows } = fixture(t, {
    "session.jsonl": [
      sessionHeader(),
      JSON.stringify({
        type: "message",
        blocks: [{ type: "text", text: "hi" }],
        createdAt: "2026-12-26T08:27:53.264Z",
        id: "user-1",
        meta: { status: "complete" },
        role: "user",
      }),
      JSON.stringify({
        type: "message",
        blocks: [{ type: "toolResult", text: "tool output" }],
        createdAt: "2026-12-26T08:27:58.000Z",
        id: "tool-1",
        meta: { status: "complete" },
        role: "tool",
      }),
      assistantUsage({
        id: "turn-1",
        inputTokens: 7674,
        outputTokens: 202,
        reasoningTokens: 74,
        totalTokens: 7876,
      }),
      assistantUsage({
        id: "turn-2",
        createdAt: "2026-12-26T08:28:00.721Z",
        inputTokens: 703,
        outputTokens: 139,
        cacheReadTokens: 7424,
        reasoningTokens: 15,
        totalTokens: 8266,
      }),
    ].join("\n") + "\n",
  });

  await parse();

  const queued = rows();
  assert.equal(queued.length, 1);
  const [row] = queued;
  assert.equal(row.source, PI_DESKTOP_SOURCE);
  assert.equal(row.model, "deepseek/deepseek-v4.1-flash");
  assert.equal(row.hour_start, "2026-12-26T08:00:00.000Z");
  assert.equal(row.input_tokens, 7674 + 703);
  assert.equal(row.cached_input_tokens, 7424);
  assert.equal(row.cache_creation_input_tokens, 0);
  assert.equal(row.output_tokens, 202 + 139);
  // Reasoning is a subset of output — informational, never added again.
  assert.equal(row.reasoning_output_tokens, 74 + 15);
  assert.equal(row.total_tokens, 7876 + 8266);
  assert.equal(row.conversation_count, 2);
});

test("sub-agent turns count once and a rerun or copied turn never double counts", async (t) => {
  const { sessionsDir, parse, rows } = fixture(t, {
    "session.jsonl": [
      sessionHeader(),
      assistantUsage({ id: "turn-1", inputTokens: 100, outputTokens: 20 }),
      // Sub-agent turns are persisted inline with agentName/parentToolCallId;
      // they are real, separately billed model calls.
      assistantUsage({
        id: "sub-1",
        createdAt: "2026-12-26T08:31:00.000Z",
        inputTokens: 40,
        outputTokens: 10,
        meta: { agentName: "explorer", parentToolCallId: "call-7" },
      }),
    ].join("\n") + "\n",
  });

  await parse();
  assert.deepEqual(
    rows().map((row) => [row.hour_start, row.total_tokens, row.conversation_count]),
    [
      ["2026-12-26T08:00:00.000Z", 120, 1],
      ["2026-12-26T08:30:00.000Z", 50, 1],
    ],
  );

  // Same transcript, unchanged: nothing new is queued.
  await parse();
  assert.equal(rows().length, 2);

  // A second file replaying an already-counted message id is a copy, not new
  // usage; its own new turn still counts exactly once.
  fs.writeFileSync(
    path.join(sessionsDir, "copy.jsonl"),
    [
      sessionHeader("copy"),
      assistantUsage({ id: "turn-1", inputTokens: 100, outputTokens: 20 }),
      assistantUsage({
        id: "copy-1",
        createdAt: "2026-12-26T08:32:00.000Z",
        inputTokens: 9,
        outputTokens: 1,
      }),
    ].join("\n") + "\n",
  );
  await parse();
  assert.deepEqual(
    rows().map((row) => [row.hour_start, row.total_tokens, row.conversation_count]),
    [
      ["2026-12-26T08:00:00.000Z", 120, 1],
      ["2026-12-26T08:30:00.000Z", 50, 1],
      // Queue rows are append-only and the latest entry per bucket wins.
      ["2026-12-26T08:30:00.000Z", 60, 2],
    ],
  );
});

test("row cost uses model pricing, folds reasoning into output, and ignores the app's cost block", async (t) => {
  const { parse, rows } = fixture(t, {
    "session.jsonl": [
      sessionHeader(),
      assistantUsage({
        id: "turn-1",
        inputTokens: 7674,
        outputTokens: 202,
        reasoningTokens: 74,
        totalTokens: 7876,
      }),
    ].join("\n") + "\n",
  });

  await parse();
  const [row] = rows();
  const pricing = getRowPricing(row);
  assert.ok(pricing.input > 0 && pricing.output > 0, "the model resolves to real rates");

  const expected =
    (row.input_tokens * pricing.input +
      row.output_tokens * pricing.output +
      row.cached_input_tokens * pricing.cache_read) /
    1_000_000;
  const cost = computeRowCost(row);
  assert.ok(cost > 0);
  assert.ok(Math.abs(cost - expected) < 1e-12, "reasoning is not billed a second time");
  assert.notEqual(cost, 999, "the app's own cost estimate is not carried into the queue");
});

test("a message without usage or without an id is skipped instead of defaulting to zero", async (t) => {
  const { parse, rows } = fixture(t, {
    "session.jsonl": [
      sessionHeader(),
      JSON.stringify({
        type: "message",
        blocks: [{ type: "text", text: "no usage recorded" }],
        createdAt: "2026-12-26T08:29:00.000Z",
        id: "assistant-no-usage",
        meta: { modelId: "deepseek/deepseek-v4.1-flash", status: "aborted" },
        role: "assistant",
      }),
      JSON.stringify({
        type: "message",
        createdAt: "2026-12-26T08:29:30.000Z",
        meta: { usage: { inputTokens: 10, outputTokens: 5, totalTokens: 15 } },
        role: "assistant",
      }),
      assistantUsage({ id: "turn-1", inputTokens: 77, outputTokens: 11 }),
    ].join("\n") + "\n",
  });

  await parse();
  assert.deepEqual(
    rows().map((row) => [row.total_tokens, row.conversation_count]),
    [[88, 1]],
  );
});
