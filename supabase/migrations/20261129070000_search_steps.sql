-- 29 Nov 2026 (Claude, autos launch Monday; owner: "We will assume 10" drivers). Of 26 bookings in 5 days, 15 ended
-- NO_AUTO / no_driver_in_radius with a 1 km circle. The search now widens in steps — 1 km, then 3 km, then
-- dispatch_settings.search_radius_m (set to 6 km here, the owner's 26 Nov value) — and rings the nearest drivers at
-- the first step that finds anyone, so close drivers still go first. Same signature and behaviour otherwise.

create or replace function public.start_search_svc(p_ride_id uuid, p_lat double precision, p_lng double precision)
returns table (driver_id uuid, driver_name text, driver_phone text, push_token text, distance_km numeric)
language plpgsql security definer set search_path = public, extensions as $$
#variable_conflict use_column
declare
  s   dispatch_settings;
  r   ride_requests;
  pt  geography := ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography;
  n   integer := 0;
  rad integer;
begin
  select * into s from dispatch_settings;
  select * into r from ride_requests where id = p_ride_id for update;
  if r.id is null or r.status <> 'AWAITING_LOCATION' then
    return;
  end if;

  update ride_requests
     set pickup_location   = pt,
         status            = 'SEARCHING',
         search_started_at = now(),
         expires_at        = now() + make_interval(secs => s.search_window_seconds)
   where id = p_ride_id
  returning * into r;

  foreach rad in array array(select distinct x from unnest(array[1000, 3000, s.search_radius_m]) x
                              where x <= s.search_radius_m order by x) loop
    insert into driver_pings (ride_id, driver_id, distance_km, destination_name, expires_at)
    select r.id, d.id, round((ST_Distance(d.last_location, pt) / 1000)::numeric, 2),
           r.destination_name, r.expires_at
      from drivers d
     where d.active
       and d.status = 'AVAILABLE'
       and d.last_location is not null
       and (d.last_ping_at > now() - make_interval(secs => s.gps_fresh_seconds)
            or d.wa_online_until > now())
       and ST_DWithin(d.last_location, pt, rad)
     order by ST_Distance(d.last_location, pt)
     limit s.max_drivers_pinged;
    get diagnostics n = row_count;
    exit when n > 0;
  end loop;

  if n = 0 then
    update ride_requests set status = 'NO_AUTO', closed_at = now(), cancel_reason = 'no_driver_in_radius'
     where id = p_ride_id;
    return;
  end if;

  if s.wa_accept_seconds > s.search_window_seconds and exists (
       select 1 from driver_pings p join drivers d on d.id = p.driver_id
        where p.ride_id = p_ride_id and d.wa_online_until > now()) then
    update ride_requests set expires_at = now() + make_interval(secs => s.wa_accept_seconds) where id = p_ride_id
    returning * into r;
    update driver_pings set expires_at = r.expires_at where ride_id = p_ride_id;
  end if;

  return query
    select d.id, d.name, d.phone, d.push_token, p.distance_km
      from driver_pings p join drivers d on d.id = p.driver_id
     where p.ride_id = p_ride_id
     order by p.distance_km;
end $$;

revoke all on function public.start_search_svc(uuid, double precision, double precision) from public, anon, authenticated;

update public.dispatch_settings set search_radius_m = 6000 where search_radius_m < 6000;
