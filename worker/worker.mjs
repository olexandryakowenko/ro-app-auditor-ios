// One isolated signal feed per RO App company. No financial records go to storage.
import { DurableObject } from "cloudflare:workers";
import { handle, updateFeed } from "./signal.mjs";

export class Inbox extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec("CREATE TABLE IF NOT EXISTS events (seq INTEGER PRIMARY KEY AUTOINCREMENT, fingerprint TEXT UNIQUE NOT NULL, received INTEGER NOT NULL)");
    this.sql.exec("CREATE INDEX IF NOT EXISTS expiry ON events(received)");
  }
  async fetch(request) {
    // No untrusted payload is passed to the Durable Object.
    const digest = request.method === "POST" ? await request.text() : null;
    const data = this.ctx.storage.transactionSync(() => updateFeed(this.sql, digest, Date.now()));
    return Response.json(data);
  }
}
export default {
  async fetch(request, env) {
    return handle(request, env, async digest => {
      const inbox = env.INBOX.get(env.INBOX.idFromName("company-v1"));
      const response = await inbox.fetch("https://internal/feed",
        digest ? {method: "POST", body: digest} : {method: "GET"});
      if (!response.ok) throw Error("storage");
      return response.json();
    });
  }
};
