// Runs the WebAssembly build of bench.blood. Usage: node bench.mjs FILE [MINUTES]
import { readFileSync } from "node:fs";

const [file, minutes = "10"] = process.argv.slice(2);
const { instance } = await WebAssembly.instantiate(readFileSync(file));
const e = instance.exports;
e.__wasm_call_ctors?.();
const length = (Number(minutes) * 60000 / 15) * 122;
const stream = e.blood_alloc(length, 16) >>> 0;
if (stream === 0) throw new Error("out of memory");
e.crimpdeq_fill(stream, length);
for (const [name, run] of [["live  ", e.crimpdeq_live], ["steady", e.crimpdeq_steady]]) {
  let best = Infinity;
  let result;
  for (let i = 0; i < 5; i++) {
    const start = performance.now();
    result = run(stream, length);
    best = Math.min(best, performance.now() - start);
  }
  console.log(`${name} ${best.toFixed(2)} ms, result ${result.toFixed(6)}`);
}
