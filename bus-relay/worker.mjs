import routeStops from "./route-stops.json" with { type: "json" };

const cacheLifetime = 15;
const maxResponseSize = 256 * 1024;

function error(message, status, upstreamStatus) {
    const headers = { "Cache-Control": "no-store" };
    if (status === 429) {
        headers["Retry-After"] = "30";
    }
    if (upstreamStatus) {
        headers["X-ReMTA-Upstream-Status"] = upstreamStatus;
    }
    return Response.json({ error: message }, { status, headers });
}

function arrivalsResponse(body, age) {
    return new Response(body, {
        headers: {
            "Content-Type": "application/json",
            "Cache-Control": "no-store",
            "X-ReMTA-Feed-Age": String(age)
        }
    });
}

async function loadPredictions(stop, route, direction, key) {
    const upstream = new URL("https://bustime.mta.info/api/siri/stop-monitoring.json");
    upstream.search = new URLSearchParams({
        version: "2", OperatorRef: "MTA", MonitoringRef: stop, LineRef: route,
        DirectionRef: direction, MaximumStopVisits: "8", key
    });
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 8_000);
    let bytes;
    try {
        const response = await fetch(upstream.href, {
            redirect: "manual",
            headers: { Accept: "application/json", "Cache-Control": "no-cache" },
            cf: { cacheTtl: 0 },
            signal: controller.signal
        });
        if (!response.ok) {
            return { failure: `http-${response.status}` };
        }
        bytes = await response.arrayBuffer();
    } finally {
        clearTimeout(timeout);
    }
    if (bytes.byteLength > maxResponseSize) {
        return { failure: "response-too-large" };
    }
    const text = new TextDecoder().decode(bytes);
    const service = JSON.parse(text)?.Siri?.ServiceDelivery;
    const deliveries = service?.StopMonitoringDelivery;
    if (text.includes(key) || !Array.isArray(deliveries) || !deliveries.length ||
        deliveries.some(item => !item || item.Status === false || item.ErrorCondition)) {
        return { failure: "invalid-siri-response" };
    }
    return { body: text };
}

export default {
    async fetch(request, env, context) {
        const url = new URL(request.url);
        if (url.pathname !== "/v1/bus-arrivals") {
            return error("Unknown endpoint", 404);
        }
        if (request.method !== "GET") {
            return error("GET required", 405);
        }
        const stop = url.searchParams.get("stop");
        const route = url.searchParams.get("route");
        const direction = url.searchParams.get("direction");
        if (!Object.hasOwn(routeStops, route) || (direction !== "0" && direction !== "1") ||
            !routeStops[route][direction]?.includes(stop)) {
            return error("Unknown bus route and stop", 400);
        }
        if (!env.BUS_TIME_KEY) {
            return error("Bus arrivals unavailable", 503);
        }
        const client = request.headers.get("CF-Connecting-IP") ?? "unknown";
        if (!(await env.BUS_ARRIVAL_REQUESTS.limit({ key: client })).success) {
            return error("Too many requests", 429);
        }
        url.search = new URLSearchParams({ stop, route, direction });
        const cacheKey = new Request(url);
        const cache = caches.default;
        const cached = await cache.match(cacheKey);
        if (cached) {
            const age = Math.floor((Date.now() - Number(cached.headers.get("X-ReMTA-Stored-At"))) / 1000);
            if (age >= 0 && age < cacheLifetime) {
                return arrivalsResponse(cached.body, age);
            }
        }
        if (!(await env.BUS_UPSTREAM_REQUESTS.limit({ key: "bustime" })).success) {
            return error("Too many requests", 429);
        }
        try {
            const { body, failure } = await loadPredictions(stop, route, direction, env.BUS_TIME_KEY);
            if (failure) {
                return error("Bus arrivals unavailable", 502, failure);
            }
            const stored = new Response(body, {
                headers: {
                    "Content-Type": "application/json",
                    "Cache-Control": `public, max-age=${cacheLifetime}`,
                    "X-ReMTA-Stored-At": String(Date.now())
                }
            });
            context.waitUntil(cache.put(cacheKey, stored).catch(() => {}));
            return arrivalsResponse(body, 0);
        } catch (cause) {
            const reason = cause instanceof SyntaxError ? "invalid-json" :
                cause?.name === "AbortError" ? "timeout" : "request-failed";
            return error("Bus arrivals unavailable", 502, reason);
        }
    }
};
