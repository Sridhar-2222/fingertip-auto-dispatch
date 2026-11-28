-- 29 Nov 2026 (owner: autos launch Monday; "take over" the auto side). A ride that a driver accepted but never
-- started stayed CONFIRMED for ever (ride 721e7ee2…, 28 Nov 12:14 IST) and kept the driver BUSY, so every short
-- message from the driver's number was relayed to that old passenger. The 5-second timer now also:
--   1. cancels a CONFIRMED ride that was not started within dispatch_settings.confirm_timeout_minutes (default 45)
--      → cancel_reason 'not_started'; the passenger gets the normal "ride cancelled, send AUTO" news (only rides
--      from the last 3 hours are ever announced, so old leftovers close silently); the WhatsApp driver is NOT sent
--      "the passenger cancelled" (wa_driver_told is set), because that would be untrue.
--   2. closes a started trip after dispatch_settings.trip_max_minutes (default 180) → COMPLETED, 'auto_closed'.
--   3. frees the driver: AVAILABLE if still online (WhatsApp online window or fresh app GPS), else OFFLINE.
-- Additive: two new settings columns with defaults; expire_due_rides_svc keeps its signature and old behaviour.

alter table public.dispatch_settings
  add column if not exists confirm_timeout_minutes integer not null default 45 check (confirm_timeout_minutes between 10 and 240),
  add column if not exists trip_max_minutes integer not null default 180 check (trip_max_minutes between 30 and 720);

create or replace function public.expire_due_rides_svc()
returns table (ride_id uuid, passenger_phone text, timed_out_driver_ids uuid[])
language plpgsql security definer set search_path = public, extensions as $$
#variable_conflict use_column
declare s dispatch_settings;
begin
  select * into s from dispatch_settings;

  update ride_requests
     set status = 'CANCELLED', cancel_reason = 'no_location', closed_at = now()
   where status = 'AWAITING_LOCATION'
     and created_at < now() - make_interval(mins => s.location_wait_minutes);

  -- (1) + (2) stale accepted rides, then (3) free their drivers.
  with stale as (
    update ride_requests r
       set status = case when r.started_at is null then 'CANCELLED' else 'COMPLETED' end,
           cancel_reason = case when r.started_at is null then 'not_started' else 'auto_closed' end,
           closed_at = now(),
           wa_driver_told = case when r.started_at is null then 'CANCELLED' else r.wa_driver_told end
     where r.status = 'CONFIRMED'
       and ((r.started_at is null and coalesce(r.confirmed_at, r.created_at) < now() - make_interval(mins => s.confirm_timeout_minutes))
         or (r.started_at is not null and r.started_at < now() - make_interval(mins => s.trip_max_minutes)))
    returning r.id, r.assigned_driver_id
  )
  update drivers d
     set status = case when (d.wa_online_until is not null and d.wa_online_until > now())
                         or (d.last_ping_at is not null and d.last_ping_at > now() - make_interval(secs => s.gps_fresh_seconds))
                       then 'AVAILABLE' else 'OFFLINE' end
    from stale
   where d.id = stale.assigned_driver_id and d.status = 'BUSY'
     -- (a statement does not see its own CTE's changes, so the rides just closed are left out by id)
     and not exists (select 1 from ride_requests o where o.assigned_driver_id = d.id and o.status = 'CONFIRMED'
                       and o.id not in (select id from stale));

  return query
  with due as (
    select r.id from ride_requests r
     where r.status = 'SEARCHING' and r.expires_at <= now()
     for update skip locked),
  closed as (
    update ride_requests r
       set status = 'NO_AUTO', closed_at = now(), cancel_reason = 'timeout'
      from due where r.id = due.id
    returning r.id, r.passenger_phone),
  pings as (
    update driver_pings p set ping_status = 'TIMEOUT', responded_at = now()
      from closed where p.ride_id = closed.id and p.ping_status = 'SENT'
    returning p.ride_id, p.driver_id)
  select c.id, c.passenger_phone,
         coalesce((select array_agg(pp.driver_id) from pings pp where pp.ride_id = c.id), '{}')
    from closed c;
end $$;

revoke all on function public.expire_due_rides_svc() from public, anon, authenticated;
