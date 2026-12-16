// Copy the wasm_of_ocaml output (built by dune) into public/ocaml/,
// where Vite serves it as static files.
import { cpSync, rmSync, mkdirSync, existsSync } from "node:fs";

const src = "_build/default/ocaml/web";
const dst = "public/ocaml";
if (!existsSync(`${src}/oa_web.bc.wasm.js`)) {
  console.error(`missing ${src}/oa_web.bc.wasm.js: did dune build succeed?`);
  process.exit(1);
}
rmSync(dst, { recursive: true, force: true });
mkdirSync(dst, { recursive: true });
cpSync(`${src}/oa_web.bc.wasm.js`, `${dst}/oa_web.bc.wasm.js`);
cpSync(`${src}/oa_web.bc.wasm.assets`, `${dst}/oa_web.bc.wasm.assets`, {
  recursive: true,
  filter: (f) => !f.endsWith(".map"),
});
console.log(`copied OCaml wasm to ${dst}/`);
