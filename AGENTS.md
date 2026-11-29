# Fingertip Auto Dispatch — rules for every helper

- Owner: Sridhar. Pilot: Karimnagar–Kothirampur. Start with SETUP.md.
- Passengers book on WhatsApp +91 78424 49808. That number already runs the Rx Fingertip bot
  (repo Sridhar-2222/rx-at-your-fingertips, whatsapp/smooth-responder-vN). Owner decision 25 Nov 2026:
  auto booking is ADDED to that bot as a module (same number). The stand-alone Edge Function in
  supabase/functions/dispatch must therefore NOT be connected to that number's webhook; its driver
  routes (/driver/accept|decline|complete) and /notify can still be used.
- No fares anywhere (owner decision): passenger and driver settle the fare themselves.
- Nothing medicine-related on WhatsApp (Rx Fingertip hard rule 00). Rides only.
- Telugu first, then English. Big taps, voice. Every action in 1–2 taps or one spoken sentence.
- Never deploy, publish, run migrations on the live Supabase, or delete anything without the owner's written OK.
- No secrets in code or chats. The driver app uses only the publishable/anon key.
- Tests: supabase/tests (local Postgres only), supabase/functions/dispatch/dispatch_test.ts (Deno),
  android-driver/test (browser). Never run test files against the live project.
- Drivers in WhatsApp (28 Nov 2026, owner: "they finish completing ride through chat bot"): migration 20261128060000_whatsapp_drivers adds the auto_wa_driver_* functions (service role only) used by bot smooth-responder v25 (Rx Fingertip repo, drivers.ts). A driver is a `drivers` row whose phone is the WhatsApp number; online = `wa_online_until` (dispatch_settings.wa_online_hours, default 4), WhatsApp offers wait wa_accept_seconds (default 90). The driver never receives the passenger PIN. Not applied to the live project until the owner says so. Local test: supabase/tests/03_whatsapp_drivers.sql.
- Stale rides (29 Nov 2026, Claude took over the auto side on owner's "Yes, take over"; autos launch Monday 30 Nov): migration 20261129013000_stale_ride_timeout (LIVE 29 Nov ~01:30 IST) — the 5-second timer (expire_due_rides_svc) also cancels a CONFIRMED ride not started within dispatch_settings.confirm_timeout_minutes (45) → 'not_started' (passenger gets the normal cancelled news if the ride is < 3 h old; the WhatsApp driver is not told "passenger cancelled"), closes a started trip after trip_max_minutes (180) → COMPLETED 'auto_closed', and frees the driver (AVAILABLE if still online, else OFFLINE). Applied live: the stuck test ride 721e7ee2 (28 Nov 12:14 IST) closed silently and driver "Owner test" went OFFLINE. Live check before applying: same SQL in a rolled-back transaction. 
- Search steps (29 Nov 2026 ~06:40 IST, owner planning 10 drivers for Monday): migration 20261129070000_search_steps (LIVE) — start_search_svc rings drivers at the first of 1 km → 3 km → search_radius_m (now 6000 = 6 km, the owner's 26 Nov value; it had been 1 km) that finds anyone, nearest first. Before: 15 of 26 bookings in 5 days ended no_driver_in_radius. Checked live in a rolled-back transaction (driver 2.49 km away found; 18 km away → NO_AUTO).
