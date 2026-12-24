const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const USD_PAIRS = [
  ["EUR/USD", "EURUSD"],
  ["GBP/USD", "GBPUSD"],
  ["USD/JPY", "USDJPY"],
  ["USD/CHF", "USDCHF"],
  ["USD/CAD", "USDCAD"],
  ["AUD/USD", "AUDUSD"],
  ["NZD/USD", "NZDUSD"],
] as const;
const CLIENT_RETRY_MS = 15 * 1000;
const FOREX_SYMBOLS = [
  "EURUSD",
  "GBPUSD",
  "USDJPY",
  "USDCHF",
  "USDCAD",
  "AUDUSD",
  "NZDUSD",
  "EURJPY",
  "GBPJPY",
  "EURGBP",
] as const;
const CRYPTO_SYMBOLS = ["XAUUSD", "BTCUSD", "ETHUSD"] as const;
type QuoteSource = "forex" | "crypto";

type JsonObject = Record<string, unknown>;

function isObject(value: unknown): value is JsonObject {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function jsonResponse(body: JsonObject, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function timestampMs(value: unknown, fallback: number): number {
  const timestamp = typeof value === "number" ? value : Date.parse(String(value ?? ""));
  return Number.isFinite(timestamp) && timestamp > 0 ? timestamp : fallback;
}

function validPrices(value: unknown, source: QuoteSource): Record<string, number> | null {
  if (!isObject(value)) return null;
  const requiredSymbols = source === "forex" ? FOREX_SYMBOLS : CRYPTO_SYMBOLS;
  const prices: Record<string, number> = {};
  for (const symbol of requiredSymbols) {
    const price = Number(value[symbol]);
    if (!Number.isFinite(price) || price <= 0) return null;
    prices[symbol] = price;
  }
  if (source === "forex" && value.XAGUSD !== undefined) {
    const price = Number(value.XAGUSD);
    if (Number.isFinite(price) && price > 0) prices.XAGUSD = price;
  }
  return prices;
}

async function marketCacheRpc(
  supabaseUrl: string,
  serviceRoleKey: string,
  body: JsonObject,
): Promise<JsonObject> {
  const response = await fetch(
    `${supabaseUrl.replace(/\/+$/, "")}/rest/v1/rpc/simulation_market_quotes_cache`,
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        apikey: serviceRoleKey,
        Authorization: `Bearer ${serviceRoleKey}`,
      },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(10000),
    },
  );
  const payload: unknown = await response.json().catch(() => null);
  if (!response.ok || !isObject(payload) || payload.ok !== true) {
    throw new Error("The shared market quote cache request failed.");
  }
  return payload;
}

async function fetchPrice(pair: string, apiKey: string): Promise<number> {
  const url = new URL("https://api.twelvedata.com/price");
  url.searchParams.set("symbol", pair);
  url.searchParams.set("apikey", apiKey);
  const response = await fetch(url, { signal: AbortSignal.timeout(10000) });
  const payload: unknown = await response.json().catch(() => null);
  if (!response.ok || !isObject(payload)) {
    throw new Error(`Twelve Data quote request failed with HTTP ${response.status}.`);
  }
  if (payload.status === "error") {
    throw new Error("Twelve Data rejected the quote request.");
  }
  const price = Number(payload.price);
  if (!Number.isFinite(price) || price <= 0) {
    throw new Error("Twelve Data returned an invalid quote.");
  }
  return price;
}

async function fetchForexPrices(apiKey: string): Promise<Record<string, number>> {
  const [quotes, silverPrice] = await Promise.all([
    Promise.all(
      USD_PAIRS.map(async ([providerSymbol, appSymbol]) =>
        [appSymbol, await fetchPrice(providerSymbol, apiKey)] as const
      ),
    ),
    fetch("https://open.er-api.com/v6/latest/USD", {
      signal: AbortSignal.timeout(10000),
    }).then(async (response) => {
      if (!response.ok) throw new Error(`Exchange-rate service returned HTTP ${response.status}.`);
      const payload: unknown = await response.json();
      if (!isObject(payload) || !isObject(payload.rates)) {
        throw new Error("Exchange-rate service returned invalid quote data.");
      }
      const rate = Number(payload.rates.XAG);
      if (!Number.isFinite(rate) || rate <= 0) {
        throw new Error("Exchange-rate service returned no usable silver quote.");
      }
      return 1 / rate;
    }).catch(() => {
      console.warn("Could not refresh the optional silver quote.");
      return null;
    }),
  ]);
  const prices: Record<string, number> = Object.fromEntries(quotes);
  prices.EURJPY = prices.EURUSD * prices.USDJPY;
  prices.GBPJPY = prices.GBPUSD * prices.USDJPY;
  prices.EURGBP = prices.EURUSD / prices.GBPUSD;
  if (silverPrice !== null) prices.XAGUSD = silverPrice;
  if ([prices.EURJPY, prices.GBPJPY, prices.EURGBP].some((price) =>
    !Number.isFinite(price) || price <= 0
  )) {
    throw new Error("Could not derive cross-currency quotes.");
  }
  return prices;
}

async function fetchCryptoPrices(): Promise<Record<string, number>> {
  const symbols = ["PAXGUSDT", "BTCUSDT", "ETHUSDT"];
  const url = new URL("https://api.binance.com/api/v3/ticker/price");
  url.searchParams.set("symbols", JSON.stringify(symbols));
  const response = await fetch(url, { signal: AbortSignal.timeout(10000) });
  const payload: unknown = await response.json().catch(() => null);
  if (!response.ok || !Array.isArray(payload)) {
    throw new Error(`Binance quote request failed with HTTP ${response.status}.`);
  }
  const symbolMap: Record<string, string> = {
    PAXGUSDT: "XAUUSD",
    BTCUSDT: "BTCUSD",
    ETHUSDT: "ETHUSD",
  };
  const prices: Record<string, number> = {};
  for (const item of payload) {
    if (!isObject(item) || typeof item.symbol !== "string") continue;
    const appSymbol = symbolMap[item.symbol];
    const price = Number(item.price);
    if (appSymbol && Number.isFinite(price) && price > 0) prices[appSymbol] = price;
  }
  if (!validPrices(prices, "crypto")) {
    throw new Error("Binance returned an incomplete quote snapshot.");
  }
  return prices;
}

type QuoteSnapshot = {
  prices?: Record<string, number>;
  updatedAt?: number;
  nextRefreshAt?: number;
  retryAfterAt?: number;
  unavailable?: boolean;
};

async function getSharedSnapshot(
  supabaseUrl: string,
  serviceRoleKey: string,
  source: QuoteSource,
  fetchQuotes: () => Promise<Record<string, number>>,
): Promise<QuoteSnapshot> {
  const now = Date.now();
  let claim: JsonObject;
  try {
    claim = await marketCacheRpc(supabaseUrl, serviceRoleKey, {
      p_cache_key: source,
      p_action: "claim",
    });
  } catch {
    return { retryAfterAt: now + CLIENT_RETRY_MS, unavailable: true };
  }

  if (claim.state === "cached") {
    const prices = validPrices(claim.prices, source);
    if (prices) {
      const updatedAt = timestampMs(claim.updated_at, now);
      return {
        prices,
        updatedAt,
        nextRefreshAt: timestampMs(claim.refresh_after, updatedAt + CLIENT_RETRY_MS),
      };
    }
  }
  if (claim.state === "refreshing") {
    const prices = validPrices(claim.prices, source);
    return {
      ...(prices ? { prices, updatedAt: timestampMs(claim.updated_at, now) } : {}),
      retryAfterAt: Math.min(
        timestampMs(claim.retry_after, now + CLIENT_RETRY_MS),
        now + CLIENT_RETRY_MS,
      ),
    };
  }
  if (claim.state === "cooldown") {
    return { retryAfterAt: timestampMs(claim.retry_after, now + CLIENT_RETRY_MS) };
  }
  if (claim.state !== "claimed" || typeof claim.lock_id !== "string") {
    return { retryAfterAt: now + CLIENT_RETRY_MS };
  }

  try {
    const prices = await fetchQuotes();
    const published = await marketCacheRpc(supabaseUrl, serviceRoleKey, {
      p_cache_key: source,
      p_action: "publish",
      p_prices: prices,
      p_lock_id: claim.lock_id,
    });
    const publishedPrices = validPrices(published.prices, source);
    if (published.state !== "published" || !publishedPrices) {
      throw new Error("The shared market quote cache rejected the new prices.");
    }
    const updatedAt = timestampMs(published.updated_at, Date.now());
    return {
      prices: publishedPrices,
      updatedAt,
      nextRefreshAt: timestampMs(published.refresh_after, updatedAt + CLIENT_RETRY_MS),
    };
  } catch (error) {
    const message = error instanceof Error ? error.message : "Market quote request failed.";
    console.error(`Could not refresh the shared ${source} market quotes.`, message);
    try {
      const failed = await marketCacheRpc(supabaseUrl, serviceRoleKey, {
        p_cache_key: source,
        p_action: "fail",
        p_lock_id: claim.lock_id,
      });
      const stalePrices = validPrices(failed.prices, source) || validPrices(claim.prices, source);
      const retryAfterAt = timestampMs(
        failed.refresh_after,
        Date.now() + (source === "forex" ? 60 : 1) * 60 * 1000,
      );
      return {
        ...(stalePrices
          ? {
            prices: stalePrices,
            updatedAt: timestampMs(failed.updated_at, timestampMs(claim.updated_at, Date.now())),
          }
          : {}),
        retryAfterAt,
      };
    } catch {
      console.error(`Could not release the shared ${source} market quote refresh lock.`);
      return { retryAfterAt: Date.now() + CLIENT_RETRY_MS };
    }
  }
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return jsonResponse({ error: "Method not allowed." }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const supabaseKey = Deno.env.get("SUPABASE_ANON_KEY") ||
    Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const apiKey = Deno.env.get("TWELVE_DATA_API_KEY");
  const testAccountNos = new Set(
    (Deno.env.get("TWELVE_DATA_TEST_ACCOUNT_NOS") ||
      Deno.env.get("TWELVE_DATA_TEST_ACCOUNT_NO") || "")
      .split(",")
      .map((accountNo) => accountNo.trim())
      .filter(Boolean),
  );
  if (!supabaseUrl || !supabaseKey || !serviceRoleKey) {
    return jsonResponse({ error: "Supabase function configuration is incomplete." }, 500);
  }
  if (!testAccountNos.size) {
    return jsonResponse({ error: "The personal test account is not configured." }, 503);
  }

  let body: unknown;
  try {
    const rawBody = await request.text();
    if (rawBody.length > 2048) {
      return jsonResponse({ error: "Request body is too large." }, 413);
    }
    body = JSON.parse(rawBody);
  } catch {
    return jsonResponse({ error: "Request body must be valid JSON." }, 400);
  }
  if (!isObject(body) || typeof body.p_token !== "string" ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(body.p_token)) {
    return jsonResponse({ error: "An active simulation session is required." }, 401);
  }

  const supabaseHeaders: Record<string, string> = {
    "Content-Type": "application/json",
    apikey: supabaseKey,
  };
  if (/^eyJ/.test(supabaseKey)) {
    supabaseHeaders.Authorization = `Bearer ${supabaseKey}`;
  }
  let sessionResponse: Response;
  try {
    sessionResponse = await fetch(
      `${supabaseUrl.replace(/\/+$/, "")}/rest/v1/rpc/client_state`,
      {
        method: "POST",
        headers: supabaseHeaders,
        body: JSON.stringify({ p_token: body.p_token }),
        signal: AbortSignal.timeout(10000),
      },
    );
  } catch {
    return jsonResponse({ error: "Could not verify the client simulation session." }, 502);
  }
  if (!sessionResponse.ok) {
    return jsonResponse({ error: "Could not verify the client simulation session." }, 502);
  }
  const session: unknown = await sessionResponse.json().catch(() => null);
  if (!isObject(session) || session.ok !== true || session.status !== "active" ||
    !(session.demo_mode === true || session.simulation_mode === true)) {
    return jsonResponse({ error: "Market quotes are available only to active simulation sessions." }, 403);
  }
  if (!testAccountNos.has(String(session.account_no ?? "").trim())) {
    return jsonResponse({ error: "Market quotes are restricted to configured personal test accounts." }, 403);
  }

  const now = Date.now();
  const [forex, crypto] = await Promise.all([
    getSharedSnapshot(
      supabaseUrl,
      serviceRoleKey,
      "forex",
      () => apiKey
        ? fetchForexPrices(apiKey)
        : Promise.reject(new Error("Twelve Data API key is not configured.")),
    ),
    getSharedSnapshot(supabaseUrl, serviceRoleKey, "crypto", fetchCryptoPrices),
  ]);
  const prices = { ...(forex.prices || {}), ...(crypto.prices || {}) };
  const forexNextRefreshAt = forex.nextRefreshAt ?? forex.retryAfterAt;
  const cryptoNextRefreshAt = crypto.nextRefreshAt ?? crypto.retryAfterAt;
  if (!Object.keys(prices).length) {
    if (forex.unavailable || crypto.unavailable) {
      return jsonResponse({ error: "The shared market quote cache is unavailable." }, 502);
    }
    const retryAfterAt = Math.min(
      forex.retryAfterAt ?? now + CLIENT_RETRY_MS,
      crypto.retryAfterAt ?? now + CLIENT_RETRY_MS,
    );
    return jsonResponse({
      error: "No shared market quote snapshot is available yet.",
      retryAfterAt,
    }, 503);
  }
  return jsonResponse({
    prices,
    forexUpdatedAt: forex.updatedAt,
    forexNextRefreshAt,
    cryptoUpdatedAt: crypto.updatedAt,
    cryptoNextRefreshAt,
  });
});