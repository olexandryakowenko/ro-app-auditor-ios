import {test} from "node:test";
import assert from "node:assert/strict";
import {DatabaseSync} from "node:sqlite";
import {createHmac,randomBytes,randomUUID} from "node:crypto";
import {handle,updateFeed} from "../signal.mjs";
const env={READER_TOKEN:randomBytes(32).toString("hex"),RO_WEBHOOK_SECRET:randomBytes(24).toString("hex")};
const db=new DatabaseSync(":memory:");
db.exec("CREATE TABLE events(seq INTEGER PRIMARY KEY AUTOINCREMENT, fingerprint TEXT UNIQUE, received INTEGER)");
const sql={exec(s,...args){const r=db.prepare(s).all(...args);return {toArray:()=>r}}};
const feed=d=>updateFeed(sql,d,Date.now());
const origin="https://probe.invalid";
const read=(token=env.READER_TOKEN)=>handle(new Request(origin+"/v1/revision",{headers:{Authorization:"Bearer "+token}}),env,feed);
const post=(id,event="Order.Created",secret=env.RO_WEBHOOK_SECRET,store=feed,enc="hex")=>{
  const sig=createHmac("sha256",secret).update(id).digest(enc);
  return handle(new Request(origin+"/v1/roapp",{method:"POST",headers:{"X-Signature":sig,"Content-Type":"application/json"},
    body:JSON.stringify({id,event_name:event,employee:{full_name:"secret field"},metadata:{amount:250}})}),env,store);
};
test("unauthorized client and invalid signature",async()=>{
 assert.equal((await read("b".repeat(64))).status,401);
 assert.equal((await post(randomUUID(),"Order.Created","bad")).status,401);
 assert.equal((await (await read()).json()).revision,0);
});
test("signed webhook, repeat deliveries, two devices, data minimization",async()=>{
 const id=randomUUID();
 const responses=await Promise.all(Array.from({length:8},()=>post(id)));
 assert.ok(responses.every(r=>r.status===200));
 const a=await (await read()).json(), b=await (await read()).json();
 assert.equal(a.revision,1);assert.deepEqual(a,b);
 assert.equal(db.prepare("SELECT count(*) AS n FROM events").get().n,1);
 const text=JSON.stringify(db.prepare("SELECT * FROM events").all());
 for(const s of [id,"secret field","amount","employee"])assert.ok(!text.includes(s));
 assert.equal((await post(randomUUID(),"Task.Created")).status,200);
 assert.equal((await (await read()).json()).revision,1);
 assert.equal((await post(randomUUID(),"Invoice.Status.Changed",env.RO_WEBHOOK_SECRET,feed,"base64")).status,200);
 assert.ok((await (await read()).json()).revision>1);
});
test("storage failure requests retry",async()=>assert.equal((await post(randomUUID(),"Sale.Deleted",env.RO_WEBHOOK_SECRET,()=>{throw Error()})).status,503));
test("strict paths, content type, size and missing config",async()=>{
 const req=(headers={},body="{}")=>new Request(origin+"/v1/roapp",{method:"POST",headers,body});
 assert.equal((await handle(req(),{},feed)).status,503);
 assert.equal((await handle(req(),env,feed)).status,415);
 const h={"X-Signature":"bogus","Content-Type":"application/json"};
 assert.equal((await handle(req(h,"{"),env,feed)).status,400);
 assert.equal((await handle(req(h,"a".repeat(66000)),env,feed)).status,413);
 assert.equal((await handle(new Request(origin+"/v1/revision?token=x"),env,feed)).status,400);
});
test("public scheduling events only signal a revision",async()=>{
 for(const name of ["Booking.Created","Booking.Status.Changed","Booking.Time.Changed","Booking.Assignee.Changed","Booking.Deleted"]){
   const before=await (await read()).json();
   const id=randomUUID();
   assert.deepEqual(await (await post(id,name)).json(),{ok:true});
   const after=await (await read()).json();
   assert.ok(after.revision>before.revision);
   await post(id,name);
   assert.deepEqual(await (await read()).json(),after);
 }
});
