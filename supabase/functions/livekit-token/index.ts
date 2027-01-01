import { AccessToken, AgentDispatchClient, RoomServiceClient } from "npm:livekit-server-sdk@2.21.0";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const AGENT_NAME = "spedo-live";

function jsonResponse(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}

function serverHttpUrl(liveKitUrl: string): string {
  if (liveKitUrl.startsWith("wss://")) return `https://${liveKitUrl.slice(6)}`;
  if (liveKitUrl.startsWith("ws://")) return `http://${liveKitUrl.slice(5)}`;
  return liveKitUrl;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });
  if (req.method !== "POST") return jsonResponse(405, { error: "POST required." });

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch (_) {
    return jsonResponse(400, { error: "Invalid request body." });
  }

  const roomName = typeof body.roomName === "string" ? body.roomName.trim() : "";
  const participantName = typeof body.participantName === "string"
    ? body.participantName.trim().slice(0, 80)
    : "";
  if (!/^[a-zA-Z0-9_-]{3,128}$/.test(roomName)) {
    return jsonResponse(400, { error: "A valid roomName is required." });
  }
  if (!participantName) {
    return jsonResponse(400, { error: "A participantName is required." });
  }

  const liveKitUrl = (Deno.env.get("LIVEKIT_URL") ?? "").trim();
  const liveKitApiKey = (Deno.env.get("LIVEKIT_API_KEY") ?? "").trim();
  const liveKitApiSecret = (Deno.env.get("LIVEKIT_API_SECRET") ?? "").trim();
  if (!liveKitUrl || !liveKitApiKey || !liveKitApiSecret) {
    return jsonResponse(503, { error: "LiveKit is not configured on the server." });
  }
  if (!/^wss?:\/\//i.test(liveKitUrl)) {
    return jsonResponse(503, { error: "LIVEKIT_URL must use ws:// or wss://." });
  }

  const companionId = body.companionId === "29" ? "29" : "23";
  const languageCode = ["gu", "hi", "en"].includes(String(body.languageCode ?? ""))
    ? String(body.languageCode)
    : "gu";
  const livePrompt = typeof body.livePrompt === "string" ? body.livePrompt.trim().slice(0, 4000) : "";
  const bondContext = typeof body.bondContext === "string" ? body.bondContext.trim().slice(0, 2000) : "";
  const metadata = JSON.stringify({
    companionId,
    languageCode,
    userName: participantName,
    livePrompt,
    bondContext,
  });
  const httpUrl = serverHttpUrl(liveKitUrl);
  const roomService = new RoomServiceClient(httpUrl, liveKitApiKey, liveKitApiSecret);
  const dispatchService = new AgentDispatchClient(httpUrl, liveKitApiKey, liveKitApiSecret);
  let roomCreated = false;

  try {
    await roomService.createRoom({ name: roomName, emptyTimeout: 360, maxParticipants: 2 });
    roomCreated = true;

    const accessToken = new AccessToken(liveKitApiKey, liveKitApiSecret, {
      identity: `spedo-${crypto.randomUUID()}`,
      name: participantName,
      ttl: 600,
    });
    accessToken.addGrant({
      roomJoin: true,
      room: roomName,
      canPublish: true,
      canSubscribe: true,
    });
    const token = await accessToken.toJwt();

    await dispatchService.createDispatch(roomName, AGENT_NAME, { metadata });
    return jsonResponse(200, { token, url: liveKitUrl });
  } catch (error) {
    if (roomCreated) {
      try {
        await roomService.deleteRoom(roomName);
      } catch (cleanupError) {
        console.error("Could not clean up failed LiveKit room", cleanupError);
      }
    }
    console.error("LiveKit room or agent dispatch failed", error);
    return jsonResponse(502, { error: "Could not start the LiveKit voice room." });
  }
});
