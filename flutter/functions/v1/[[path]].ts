interface Env {
  /** Cloud Run service URL, e.g. https://advisor-abc-uc.a.run.app */
  CLOUD_RUN_ORIGIN: string;
  /** JSON for a dedicated Google service account, stored as a Pages secret. */
  GCP_SERVICE_ACCOUNT_KEY: string;
}

interface PagesContext {
  request: Request;
  env: Env;
}

interface ServiceAccountKey {
  client_email: string;
  private_key: string;
  token_uri?: string;
}

interface TokenResponse {
  access_token?: string;
  expires_in?: number;
  token?: string;
}

let cachedIdToken: { value: string; expiresAt: number } | undefined;

const encoder = new TextEncoder();
const TOKEN_URI = "https://oauth2.googleapis.com/token";
const ID_TOKEN_CREATOR = "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts";
const HOP_BY_HOP_HEADERS = [
  "connection",
  "keep-alive",
  "proxy-authenticate",
  "proxy-authorization",
  "te",
  "trailer",
  "transfer-encoding",
  "upgrade",
];

function base64Url(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}

function pemToBytes(pem: string): Uint8Array {
  const base64 = pem
    .replace(/\\n/g, "\n")
    .replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, "");
  const binary = atob(base64);
  return Uint8Array.from(binary, (character) => character.charCodeAt(0));
}

async function signServiceAccountJwt(
  account: ServiceAccountKey,
  tokenUri: string,
): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const header = base64Url(encoder.encode(JSON.stringify({ alg: "RS256", typ: "JWT" })));
  const claims = base64Url(
    encoder.encode(
      JSON.stringify({
        iss: account.client_email,
        scope: "https://www.googleapis.com/auth/cloud-platform",
        aud: tokenUri,
        iat: now,
        exp: now + 3600,
      }),
    ),
  );
  const unsigned = `${header}.${claims}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToBytes(account.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, encoder.encode(unsigned));
  return `${unsigned}.${base64Url(new Uint8Array(signature))}`;
}

async function readJson(response: Response): Promise<TokenResponse> {
  if (!response.ok) throw new Error(`Google token endpoint returned ${response.status}`);
  return (await response.json()) as TokenResponse;
}

async function getCloudRunIdToken(env: Env, audience: string): Promise<string> {
  if (cachedIdToken && cachedIdToken.expiresAt - Date.now() > 60_000) {
    return cachedIdToken.value;
  }

  const account = JSON.parse(env.GCP_SERVICE_ACCOUNT_KEY) as ServiceAccountKey;
  if (!account.client_email || !account.private_key) {
    throw new Error("The service account key is missing client_email or private_key");
  }
  const tokenUri = account.token_uri || TOKEN_URI;
  const assertion = await signServiceAccountJwt(account, tokenUri);
  const form = new URLSearchParams({
    grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
    assertion,
  });
  const oauth = await readJson(
    await fetch(tokenUri, {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded" },
      body: form,
    }),
  );
  if (!oauth.access_token) throw new Error("Google did not return an access token");

  const serviceAccount = encodeURIComponent(account.client_email);
  const identity = await readJson(
    await fetch(`${ID_TOKEN_CREATOR}/${serviceAccount}:generateIdToken`, {
      method: "POST",
      headers: {
        authorization: `Bearer ${oauth.access_token}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ audience, includeEmail: true }),
    }),
  );
  if (!identity.token) throw new Error("Google did not return an ID token");

  // Google ID tokens last one hour. Refresh a little early to avoid edge-of-expiry failures.
  cachedIdToken = { value: identity.token, expiresAt: Date.now() + 55 * 60_000 };
  return identity.token;
}

export async function onRequest({ request, env }: PagesContext): Promise<Response> {
  if (!env.CLOUD_RUN_ORIGIN || !env.GCP_SERVICE_ACCOUNT_KEY) {
    return new Response("Cloud Run proxy is not configured", { status: 500 });
  }

  const incoming = new URL(request.url);
  const origin = env.CLOUD_RUN_ORIGIN.replace(/\/+$/, "");
  const destination = new URL(`${incoming.pathname}${incoming.search}`, origin);

  try {
    const idToken = await getCloudRunIdToken(env, origin);
    const headers = new Headers(request.headers);
    for (const name of HOP_BY_HOP_HEADERS) headers.delete(name);
    headers.delete("host");
    headers.delete("content-length");
    // Cloud Run checks this header for IAM and leaves Authorization for the app's session token.
    headers.set("X-Serverless-Authorization", `Bearer ${idToken}`);

    const upstream = await fetch(destination, {
      method: request.method,
      headers,
      body: request.method === "GET" || request.method === "HEAD" ? undefined : request.body,
      redirect: "manual",
      cache: "no-store",
    });

    const responseHeaders = new Headers(upstream.headers);
    for (const name of HOP_BY_HOP_HEADERS) responseHeaders.delete(name);
    responseHeaders.delete("content-length");
    if (responseHeaders.get("content-type")?.includes("text/event-stream")) {
      responseHeaders.set("cache-control", "no-cache, no-transform");
    }

    // Passing the response body through keeps SSE incremental; it is not buffered here.
    return new Response(upstream.body, {
      status: upstream.status,
      statusText: upstream.statusText,
      headers: responseHeaders,
    });
  } catch (error) {
    console.error("Cloud Run proxy failed", error instanceof Error ? error.message : "unknown error");
    return new Response("Backend unavailable", { status: 502 });
  }
}
