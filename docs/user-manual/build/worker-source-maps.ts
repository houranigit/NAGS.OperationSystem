import MagicString from "magic-string";
import type { Plugin } from "vite";

const prefixPlugins = new Set([
  "rsc:inject-async-local-storage",
  "vinext:cloudflare-framework-tracing",
]);

const chunkPlugins = new Set([
  "rsc:virtual:vite-rsc/assets-manifest",
  "vinext:action-owner-manifest",
  "vinext:config",
]);

// Each pinned hook inserts one import or replaces one manifest path or route
// stub. Map that span and leave the hook's output and any upstream map intact.
function withSourceMap<T>(before: string, result: T) {
  const output = typeof result === "string" ? { code: result } : result;
  if (!output || typeof output !== "object" || !("code" in output)) return result;
  if ("map" in output && output.map != null) return result;
  const after = output.code;
  if (typeof after !== "string" || after === before) return result;

  let end = before.length;
  let newEnd = after.length;
  while (end > 0 && newEnd > 0 && before[end - 1] === after[newEnd - 1]) {
    end--;
    newEnd--;
  }
  let start = 0;
  while (start < end && start < newEnd && before[start] === after[start]) start++;

  const mapped = new MagicString(before);
  const replacement = after.slice(start, newEnd);
  if (start === end) mapped.appendLeft(start, replacement);
  else mapped.overwrite(start, end, replacement);
  return { ...output, code: after, map: mapped.generateMap({ hires: true }) };
}

export function workerSourceMaps(): Plugin {
  return {
    name: "worker-source-maps",
    apply: "build",
    configResolved({ plugins }) {
      for (const plugin of plugins) {
        if (prefixPlugins.has(plugin.name) && typeof plugin.transform === "object") {
          const transform = plugin.transform.handler;
          plugin.transform.handler = async function (code, ...args) {
            return withSourceMap(code, await transform.call(this, code, ...args));
          };
        }

        const hook = plugin.renderChunk;
        if (!hook || !chunkPlugins.has(plugin.name)) continue;
        const render = typeof hook === "function" ? hook : hook.handler;
        plugin.renderChunk = {
          ...(typeof hook === "function" ? {} : hook),
          async handler(code, ...args) {
            return withSourceMap(code, await render.call(this, code, ...args));
          },
        };
      }
    },
  };
}
