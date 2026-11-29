const luaparse = require("luaparse");
const fs = require("fs");
const files = process.argv.slice(2);
for (const f of files) {
  const src = fs.readFileSync(f, "utf8");
  try {
    luaparse.parse(src, { luaVersion: "5.3" });
    console.log("OK  " + f + "  (" + src.length + " bytes)");
  } catch (e) {
    console.log("ERR " + f + ": " + e.message);
  }
}