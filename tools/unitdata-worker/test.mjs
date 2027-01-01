import assert from "node:assert";
import { clean } from "./site/_worker.js";
const ok = [{ cost: 1, damage: 5, attack_cooldown: 2, range: 20, hits: [{ kind: "cone", size: 90, weight: 1, x: "drop" }] }];
assert.deepEqual(JSON.parse(JSON.stringify(clean(ok))), [{ cost: 1, damage: 5, attack_cooldown: 2, range: 20, hits: [{ weight: 1, kind: "cone", size: 90 }] }]);
for (const bad of [null, [], {}, [{}], [{ ...ok[0], damage: "9" }], [{ ...ok[0], damage: -1 }], [{ ...ok[0], hits: [] }], [{ ...ok[0], hits: [{ weight: null }] }], Array(31).fill(ok[0])]) assert.equal(clean(bad), undefined);
// The same SQL on a real SQLite: the majority wins, a tie keeps the first, most votes come first.
const { DatabaseSync } = await import("node:sqlite");
const { readFileSync } = await import("node:fs");
const db = new DatabaseSync(":memory:");
db.exec(readFileSync(new URL("schema.sql", import.meta.url), "utf8"));
for (const row of [["1", "a", "x", 1], ["2", "a", "y", 2], ["1", "b", "x", 1], ["2", "b", "y", 2], ["3", "b", "y", 3]]) db.prepare("INSERT INTO votes VALUES (?,?,?,?)").run(...row);
const sql = readFileSync(new URL("site/_worker.js", import.meta.url), "utf8").match(/WINNERS = `([^`]+)`/)[1];
assert.deepEqual(db.prepare(sql).all().map((r) => r.id + r.levels), ["by", "ax"]);
console.log("worker ok");
