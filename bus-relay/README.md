# reMTA bus arrivals relay

The Worker keeps one MTA Bus Time API key on the server. reMTA sends a route, stop and direction to the Worker over HTTPS. The Worker validates the combination against the app catalog and caches successful predictions for up to 15 seconds.

## Deploy to Cloudflare Workers

Use a Cloudflare account with a Workers subdomain and one [MTA Bus Time developer key](https://register.developer.obanyc.com/). Run these commands from this directory with Python 3 and Node.js 22 or later.

```sh
python build_routes.py
npx wrangler@4 login
npx wrangler@4 deploy
npx wrangler@4 secret put BUS_TIME_KEY
```

Wrangler prompts for the key in the last command. The deploy command prints the HTTPS address. A request to the following path should return JSON with HTTP 200 and an `X-ReMTA-Feed-Age` header, even when the stop has zero predictions.

```text
/v1/bus-arrivals?stop=308209&route=MTA%20NYCT_B63&direction=0
```

Set `RMBusArrivalsURL` in `../Resources/Info.plist` to the deployed HTTPS URL followed by `/v1/bus-arrivals`. Build with `make ipa FINALPACKAGE=1` from the app directory and confirm the endpoint works on an iOS 6 device before release. The IPA contains only the public relay URL. The Worker is hosted separately.

Regenerate the allowlist when refreshing the app's bundled bus catalog.
