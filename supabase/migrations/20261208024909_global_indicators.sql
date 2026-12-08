create schema global_indicators_private;
grant usage on schema global_indicators_private to authenticated;

create table global_indicators_private.admins (
  user_id uuid primary key references auth.users (id) on delete cascade
);

-- Use the current Administration accounts without trusting client-editable staff data at runtime.
insert into global_indicators_private.admins (user_id)
select distinct userid
from public.staff
where medicalstaffid in (59726, 66931, 57492);

alter table global_indicators_private.admins enable row level security;
revoke all on global_indicators_private.admins from public, anon, authenticated;
grant select on global_indicators_private.admins to authenticated;

create policy "Read own indicator administrator membership"
on global_indicators_private.admins for select to authenticated
using (user_id = (select auth.uid()));

create table public.global_indicator_thresholds (
  indicator_key text primary key check (indicator_key in (
    'hb_dropping', 'ca_high', 'ca_low', 'po4_rising',
    'urr_dropping', 'ktv_dropping', 'pth_rising', 'ocm_ktv_dropping'
  )),
  threshold numeric not null check (threshold > 0 and threshold < 'Infinity'::numeric)
);

insert into public.global_indicator_thresholds (indicator_key, threshold) values
  ('hb_dropping', 10),
  ('ca_high', 2.6),
  ('ca_low', 2.1),
  ('po4_rising', 1.8),
  ('urr_dropping', 65),
  ('ktv_dropping', 1.2),
  ('pth_rising', 59),
  ('ocm_ktv_dropping', 1.2);

alter table public.global_indicator_thresholds enable row level security;
revoke all on public.global_indicator_thresholds from public, anon, authenticated;
grant select, update (threshold) on public.global_indicator_thresholds to authenticated;

create policy "Read global indicator thresholds"
on public.global_indicator_thresholds for select to authenticated
using (true);

create policy "Administrators can edit global indicator thresholds"
on public.global_indicator_thresholds for update to authenticated
using ((select exists (select 1 from global_indicators_private.admins)))
with check ((select exists (select 1 from global_indicators_private.admins)));

create function public.get_global_indicators(p_vascular_access text default null)
returns table (
  indicator_key text,
  threshold numeric,
  comparison text,
  total_active bigint,
  tested_count bigint,
  affected_patients jsonb,
  can_edit_thresholds boolean
)
language sql
stable
security invoker
set search_path = ''
as $$
  with active_patients as (
    select p.pcid, p.name, p.vaccess, p.hall_main, p.day_main, p.shift_main, p.outposition
    from public.patients p
    where p.status = 'Active'
      and (p_vascular_access is null or p.vaccess = p_vascular_access)
  ), observations as (
    select bw.pcid, lab.lab_key, lab.result,
      coalesce(
        bw.dateofresult,
        case when bw.monthnum is not null and bw.year between 1 and 9999
          then make_date(bw.year, bw.monthnum, 1)::timestamp at time zone 'Asia/Muscat'
        end,
        bw.created_at
      ) as result_at,
      bw.created_at, bw.id as tie_breaker
    from active_patients p
    join public.bloodweek bw on bw.pcid = p.pcid
    cross join lateral (values
      ('hb', bw.cbchb), ('ca', bw.bca), ('po4', bw.bpo4),
      ('urr', bw.effurr), ('ktv', bw.effktv), ('ocm_ktv', bw.machine_ktv)
    ) as lab(lab_key, result)
    where lab.result > '-Infinity'::real and lab.result < 'Infinity'::real

    union all

    select pt.pcid, 'pth', pt.pthresult, pt.pthdate, pt.created_at, null::bigint
    from active_patients p
    join public.parathyroid pt on pt.pcid = p.pcid
    where pt.pthresult > '-Infinity'::real and pt.pthresult < 'Infinity'::real
  ), ranked as (
    select pcid, lab_key, result, lead(result) over recent as previous_result,
      row_number() over recent as position
    from observations
    window recent as (partition by pcid, lab_key order by
      result_at desc nulls last, created_at desc nulls last, tie_breaker desc nulls last)
  ), rules(indicator_key, lab_key, comparison) as (
    values
      ('hb_dropping', 'hb', 'below_dropped'),
      ('ca_high', 'ca', 'at_or_above'),
      ('ca_low', 'ca', 'below'),
      ('po4_rising', 'po4', 'above_rose'),
      ('urr_dropping', 'urr', 'at_or_below_dropped'),
      ('ktv_dropping', 'ktv', 'at_or_below_not_rising'),
      ('pth_rising', 'pth', 'above_rose'),
      ('ocm_ktv_dropping', 'ocm_ktv', 'at_or_below_not_rising')
  )
  select r.indicator_key, t.threshold, r.comparison,
    (select count(*) from active_patients),
    count(l.pcid),
    coalesce(jsonb_agg(jsonb_build_object(
      'pcid', p.pcid, 'name', p.name, 'vaccess', p.vaccess,
      'hall_main', p.hall_main, 'day_main', p.day_main, 'shift_main', p.shift_main
    ) order by p.pcid) filter (where case r.comparison
      when 'below_dropped' then l.result::numeric < t.threshold and l.result < l.previous_result
      when 'at_or_above' then l.result::numeric >= t.threshold and p.outposition is distinct from true
      when 'below' then l.result::numeric < t.threshold and p.outposition is distinct from true
      when 'above_rose' then l.result::numeric > t.threshold and l.result > l.previous_result
      when 'at_or_below_dropped' then l.result::numeric <= t.threshold and l.result < l.previous_result
      when 'at_or_below_not_rising' then l.result::numeric <= t.threshold and l.result <= l.previous_result
    end), '[]'::jsonb),
    (select exists (select 1 from global_indicators_private.admins))
  from rules r
  join public.global_indicator_thresholds t using (indicator_key)
  left join ranked l on l.lab_key = r.lab_key and l.position = 1
  left join active_patients p on p.pcid = l.pcid
  group by r.indicator_key, t.threshold, r.comparison;
$$;

revoke execute on function public.get_global_indicators(text) from public, anon, authenticated;
grant execute on function public.get_global_indicators(text) to authenticated;
