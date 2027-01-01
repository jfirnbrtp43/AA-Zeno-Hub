import assert from "node:assert";
import { clean, winners } from "./site/_worker.js";
const ok = [{ cost: 1, damage: 5, attack_cooldown: 2, range: 20, hits: [{ kind: "cone", size: 90, weight: 1, x: "drop" }] }];
assert.deepEqual(JSON.parse(JSON.stringify(clean(ok))), [{ cost: 1, damage: 5, attack_cooldown: 2, range: 20, hits: [{ weight: 1, kind: "cone", size: 90 }] }]);
for (const bad of [null, [], {}, [{}], [{ ...ok[0], damage: "9" }], [{ ...ok[0], damage: -1 }], [{ ...ok[0], hits: [] }], [{ ...ok[0], hits: [{ weight: null }] }], Array(31).fill(ok[0])]) assert.equal(clean(bad), undefined);
const won = winners([{ id: "a", levels: "x", votes: 1 }, { id: "a", levels: "y", votes: 1 }, { id: "b", levels: "x", votes: 1 }, { id: "b", levels: "y", votes: 2 }]);
assert.deepEqual(won.map((r) => r.id + r.levels), ["ax", "by"]);
console.log("worker ok");
