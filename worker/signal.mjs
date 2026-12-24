const encoder = new TextEncoder();
const reply = (status, data = {}) => Response.json(data, {
  status, headers: {"cache-control":"private, no-store","x-content-type-options":"nosniff"}
});
const eventNames = new Set([
  "Booking.Created", "Booking.Status.Changed", "Booking.Time.Changed", "Booking.Assignee.Changed", "Booking.Deleted",
  "Order.Created", "Order.Amount.Changed", "Order.Status.Changed", "Order.Deleted",
  "Sale.Created", "Sale.Deleted", "Invoice.Created", "Invoice.Status.Changed", "Invoice.Deleted"
]);
const hex = bytes => Array.from(new Uint8Array(bytes), b=>b.toString(16).padStart(2,"0")).join("");
function signatureBytes(header) {
  const value = (header || "").trim().replace(/^sha256=/i,"");
  if (/^[0-9a-f]{64}$/i.test(value)) return Uint8Array.from(value.match(/../g), item => parseInt(item,16));
  if (/^[A-Za-z0-9+/]{43}=$/.test(value)) return Uint8Array.from(atob(value), c=>c.charCodeAt(0));
  return null;
}
async function authentic(id, received, secret) {
  const signature = signatureBytes(received);
  if (!signature) return false;
  const key = await crypto.subtle.importKey("raw", encoder.encode(secret), {name:"HMAC",hash:"SHA-256"},false,["verify"]);
  return crypto.subtle.verify("HMAC",key,signature,encoder.encode(id));
}
async function same(a,b) {
  const hash = async s=>new Uint8Array(await crypto.subtle.digest("SHA-256",encoder.encode(s)));
  const [x,y] = await Promise.all([hash(a),hash(b)]);
  let diff=0;
  for(let i=0;i<32;i++) diff |= x[i]^y[i];
  return diff===0;
}
async function payload(request) {
  if (!request.body) return null;
  const reader = request.body.getReader();
  const decoder = new TextDecoder("utf-8",{fatal:true});
  let size = 0, text = "";
  for (;;) {
    const {done,value} = await reader.read();
    if (done) break;
    size+=value.byteLength;
    if (size>65536) { await reader.cancel(); throw new RangeError(); }
    text+=decoder.decode(value,{stream:true});
  }
  return JSON.parse(text+decoder.decode());
}
// Deduplicate before incrementing the revision. Keep the newest row even after 7 quiet days.
export function updateFeed(sql,digest,now) {
  if(digest!==null) {
    if(!/^[a-f0-9]{64}$/.test(digest)) throw Error("fingerprint");
    sql.exec("INSERT OR IGNORE INTO events(fingerprint,received) VALUES (?,?)",digest,now);
    sql.exec("DELETE FROM events WHERE received < ? AND seq < (SELECT MAX(seq) FROM events)",now-7*86400000);
  }
  const last=sql.exec("SELECT seq,received FROM events ORDER BY seq DESC LIMIT 1").toArray()[0];
  return {revision:last?.seq??0,receivedAt:last?.received??null};
}
export async function handle(request,env,feed) {
  try {
    const url=new URL(request.url);
    if(url.search || url.protocol!=="https:" && !["127.0.0.1","localhost"].includes(url.hostname)) return reply(400);
    if(url.pathname==="/health" && request.method==="GET") return reply(200,{service:"ro-auditor-signal",version:1});
    if(!["/v1/roapp","/v1/revision"].includes(url.pathname))return reply(404);
    if(!env.RO_WEBHOOK_SECRET || !/^[a-f0-9]{64}$/.test(env.READER_TOKEN||"") || env.READER_TOKEN===env.RO_WEBHOOK_SECRET) return reply(503);
    if(url.pathname==="/v1/revision"){
      if(request.method!=="GET")return reply(405);
      const h=request.headers.get("Authorization")||"";
      if(h.length!==71 || !await same(h,"Bearer "+env.READER_TOKEN))return reply(401);
      return reply(200,await feed(null));
    }
    if(request.method!=="POST")return reply(405);
    if(!/^application\/json(?:\s*;|$)/i.test(request.headers.get("content-type")||""))return reply(415);
    if(Number(request.headers.get("content-length"))>65536)return reply(413);
    if(!request.headers.has("X-Signature"))return reply(401);
    let data;
    try{ data=await payload(request); } catch(e){ return reply(e instanceof RangeError?413:400); }
    if(!data || typeof data.id!=="string" || !/^[a-zA-Z0-9-]{1,128}$/.test(data.id)) return reply(400);
    if(!await authentic(data.id,request.headers.get("X-Signature"),env.RO_WEBHOOK_SECRET))return reply(401);
    // Only the id is signed. Never use webhook fields as payment data or as API paths.
    if(typeof data.event_name!=="string")return reply(400);
    if(!eventNames.has(data.event_name.trim()))return reply(200,{ignored:true});
    const digest=hex(await crypto.subtle.digest("SHA-256",encoder.encode(data.id)));
    await feed(digest);
    return reply(200,{ok:true});
  } catch {return reply(503);}
}
