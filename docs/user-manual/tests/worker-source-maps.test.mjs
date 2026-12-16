import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { originalPositionFor, TraceMap } from "@jridgewell/trace-mapping";

test("the built Worker maps asset requests back to the TypeScript call site", async () => {
  const bundle = await readFile(new URL("../dist/server/index.js", import.meta.url), "utf8");
  const map = await readFile(new URL("../dist/server/index.js.map", import.meta.url), "utf8");
  const source = await readFile(new URL("../worker/index.ts", import.meta.url), "utf8");

  const call = "ASSETS.fetch";
  const offset = bundle.indexOf(call);
  assert.ok(offset >= 0, "missing asset request in the built Worker");
  const lines = bundle.slice(0, offset).split("\n");
  const position = originalPositionFor(new TraceMap(map), {
    line: lines.length,
    column: lines.at(-1).length,
  });

  assert.match(position.source, /\/worker\/index\.ts$/);
  const line = source.split("\n")[position.line - 1];
  assert.equal(line.slice(position.column, position.column + call.length), call);
});
