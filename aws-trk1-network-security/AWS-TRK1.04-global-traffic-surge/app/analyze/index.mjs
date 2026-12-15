// HailWatch streaming assessment API (POST /v1/claims/analyze), with a per-insurer token ledger.
// 1 who is calling: the API key ID -> insurer   2 reserve tokens with a conditional write (429 if not enough)
// 3 stream the answer (Bedrock, or a labelled stand-in if the account has no model quota)
// 4 reconcile: record the actual tokens and give back the rest. An Idempotency-Key header stops double charging.
import { DynamoDBClient, UpdateItemCommand, PutItemCommand } from "@aws-sdk/client-dynamodb";
import { BedrockRuntimeClient, ConverseStreamCommand } from "@aws-sdk/client-bedrock-runtime";

const ddb = new DynamoDBClient({});
const br = new BedrockRuntimeClient({});
const TABLE = process.env.LEDGER_TABLE;
const KEYS = JSON.parse(process.env.INSURER_KEYS || "{}");
const RESERVE = 400; // tokens reserved per request before the model is called

const send = (stream, code, obj) => {
  const s = awslambda.HttpResponseStream.from(stream, { statusCode: code, headers: { "Content-Type": "application/json" } });
  s.write(JSON.stringify(obj));
  s.end();
};

export const handler = awslambda.streamifyResponse(async (event, responseStream) => {
  const insurer = KEYS[event.requestContext?.identity?.apiKeyId];
  if (!insurer) return send(responseStream, 403, { error: "unknown API key" });
  const body = JSON.parse(event.body || "{}");
  const idem = event.headers?.["Idempotency-Key"] || event.headers?.["idempotency-key"];
  const pk = { S: `insurer#${insurer}` };

  if (idem) {
    try {
      await ddb.send(new PutItemCommand({ TableName: TABLE, Item: { pk: { S: `req#${insurer}#${idem}` }, at: { S: new Date().toISOString() } },
        ConditionExpression: "attribute_not_exists(pk)" }));
    } catch (e) {
      if (e.name === "ConditionalCheckFailedException") return send(responseStream, 409, { error: "duplicate request: already charged", idempotency_key: idem });
      throw e;
    }
  }

  let remaining;
  try {
    const r = await ddb.send(new UpdateItemCommand({ TableName: TABLE, Key: { pk },
      UpdateExpression: "SET remaining = remaining - :r", ConditionExpression: "remaining >= :r",
      ExpressionAttributeValues: { ":r": { N: String(RESERVE) } }, ReturnValues: "UPDATED_NEW" }));
    remaining = Number(r.Attributes.remaining.N);
  } catch (e) {
    if (e.name === "ConditionalCheckFailedException")
      return send(responseStream, 429, { error: "token allowance used up", insurer, needed: RESERVE, model_called: false });
    throw e;
  }

  const out = awslambda.HttpResponseStream.from(responseStream, {
    statusCode: 200, headers: { "Content-Type": "text/plain; charset=utf-8", "X-Insurer": insurer } });
  const prompt = `You assess hail damage claims for an insurer. Claim ${body.claim_id || "?"}: ${body.text || "roof hail damage reported"}. ` +
    "In under 80 words: likely damage, what evidence to request, and whether an adjuster must inspect.";
  let used = 0, mode = "bedrock";
  try {
    const r = await br.send(new ConverseStreamCommand({ modelId: process.env.MODEL_ID,
      messages: [{ role: "user", content: [{ text: prompt }] }], inferenceConfig: { maxTokens: 300 } }));
    for await (const ev of r.stream) {
      if (ev.contentBlockDelta?.delta?.text) out.write(ev.contentBlockDelta.delta.text);
      if (ev.metadata?.usage) used = ev.metadata.usage.totalTokens;
    }
  } catch (e) {
    // No model quota or access in this account: stream a clearly labelled stand-in so the streaming path,
    // the ledger and the 429 can still be shown. The episode says which one ran.
    mode = `stand-in (${e.name})`;
    const text = `[STAND-IN ANSWER: the model was not called (${e.name})] Claim ${body.claim_id || "?"}: hail damage to the roof is likely. ` +
      "Request dated photos of every slope and the gutters, and the roof's age. An adjuster must inspect before payment.";
    for (const w of text.split(" ")) { out.write(w + " "); await new Promise((res) => setTimeout(res, 40)); }
    used = Math.ceil(text.split(" ").length * 1.3) + Math.ceil(prompt.split(" ").length * 1.3);
  }
  const refund = Math.max(0, RESERVE - used);
  const r = await ddb.send(new UpdateItemCommand({ TableName: TABLE, Key: { pk },
    UpdateExpression: "SET remaining = remaining + :g ADD used_total :u, calls :one",
    ExpressionAttributeValues: { ":g": { N: String(refund) }, ":u": { N: String(used) }, ":one": { N: "1" } }, ReturnValues: "ALL_NEW" }));
  out.write(`\n\n[ledger] insurer=${insurer} model=${mode} reserved=${RESERVE} used=${used} remaining=${r.Attributes.remaining.N}\n`);
  out.end();
});
