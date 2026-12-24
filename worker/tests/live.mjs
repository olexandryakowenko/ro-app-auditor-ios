// Synthetic traffic only. Run against local Wrangler or your isolated test Worker.
import {createHmac,randomUUID} from "node:crypto";
import assert from "node:assert/strict";
const root=process.env.PROBE_URL||"http://127.0.0.1:8779";
const send=async (route,opts={},expected=200)=>{
 const response=await fetch(root+route,{...opts,redirect:"error",signal:AbortSignal.timeout(7000)});
 assert.equal(response.status,expected);
 return response.json();
};
const read=()=>send("/v1/revision",{headers:{Authorization:"Bearer "+process.env.READER_TOKEN}});
const id=randomUUID();
const sig=createHmac("sha256",process.env.RO_WEBHOOK_SECRET).update(id).digest("hex");
const post=(s,code)=>send("/v1/roapp",{method:"POST",headers:{"X-Signature":s,"Content-Type":"application/json"},body:JSON.stringify({id,event_name:"Order.Amount.Changed"})},code);
assert.equal((await send("/health")).version,1);
await send("/v1/revision",{},401);
const before=await read();
await post("0".repeat(64),401);
assert.equal((await read()).revision,before.revision);
await post(sig,200);
const first=await read();
assert.ok(first.revision>before.revision);
await post(sig,200);
assert.deepEqual(first,await read());
console.log("PASS health, invalid token, invalid signature, signed signal, deduplication, independent read");
