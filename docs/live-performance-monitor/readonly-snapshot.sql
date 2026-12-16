-- Read-only aggregated TV dashboard. No member identifiers or financial writes.
CREATE OR REPLACE FUNCTION public.bgm_live_performance_snapshot(p_finance boolean DEFAULT true)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = '' AS $$
WITH clock AS (
 SELECT statement_timestamp() AS ts, (statement_timestamp() AT TIME ZONE 'Europe/Malta')::date AS d
), bounds AS (
 SELECT ts,d,(d::timestamp AT TIME ZONE 'Europe/Malta') AS day_start,
 date_trunc('month',d::timestamp)::date AS month_start,
 date_trunc('year',d::timestamp)::date AS year_start,
 (date_trunc('year',d::timestamp)-interval '1 year')::date AS prior_year_start,
 ((d-1)-interval '1 year')::date AS prior_end,ts-interval '60 minutes' AS graph_start FROM clock
), gyms AS (
 SELECT id,coalesce(nullif(name,''),nullif(short_name,''),id) AS name FROM public.bgm_gyms WHERE status='active'
), visits AS (
 SELECT c.gym_id,count(*) FILTER(WHERE c.checkin_at>=b.day_start)::integer AS today_visits
 FROM public.bgm_member_checkins c JOIN gyms g ON g.id=c.gym_id CROSS JOIN bounds b
 WHERE c.checkin_at>=least(b.day_start,b.graph_start) AND c.checkin_at<b.ts
 GROUP BY c.gym_id
), buckets AS (
 SELECT c.gym_id,floor(extract(epoch FROM (c.checkin_at-b.graph_start))/300)::integer AS bin,count(*)::integer AS n
 FROM public.bgm_member_checkins c JOIN gyms g ON g.id=c.gym_id CROSS JOIN bounds b
 WHERE c.checkin_at>=b.graph_start AND c.checkin_at<b.ts
 GROUP BY c.gym_id,bin
), graph AS (
 SELECT g.id,jsonb_agg(coalesce(k.n,0) ORDER BY i.bin) AS activity
 FROM gyms g CROSS JOIN generate_series(0,11) AS i(bin)
 LEFT JOIN buckets k ON k.gym_id=g.id AND k.bin=i.bin GROUP BY g.id
), coverage AS (
 SELECT g.id,min(r.business_date) AS first_day,max(r.shift_ended_at) AS cutoff
 FROM gyms g LEFT JOIN public.bgm_end_of_day_reports r ON r.gym_id=g.id AND p_finance
 WHERE p_finance GROUP BY g.id
), periods AS (
 SELECT c.*,greatest(b.prior_year_start,c.first_day) AS compare_start,
 (greatest(b.prior_year_start,c.first_day)+interval '1 year')::date AS current_compare_start
 FROM coverage c CROSS JOIN bounds b
), closed AS (
 SELECT p.id,p.first_day,p.cutoff,p.compare_start,p.current_compare_start,
 coalesce(sum(r.gross_cents) FILTER(WHERE r.business_date=b.d),0) AS today_closed,
 coalesce(sum(r.gross_cents) FILTER(WHERE r.business_date>=b.month_start),0) AS month_closed,
 coalesce(sum(r.gross_cents) FILTER(WHERE r.business_date>=b.year_start),0) AS year_closed,
 sum(r.gross_cents) FILTER(WHERE r.business_date BETWEEN p.compare_start AND b.prior_end) AS prior_amount,
 sum(r.gross_cents) FILTER(WHERE r.business_date BETWEEN p.current_compare_start AND b.d-1) AS current_comparable
 FROM periods p CROSS JOIN bounds b LEFT JOIN public.bgm_end_of_day_reports r ON r.gym_id=p.id
 AND r.business_date BETWEEN b.prior_year_start AND b.d
 GROUP BY p.id,p.first_day,p.cutoff,p.compare_start,p.current_compare_start
), open_payments AS (
 SELECT p.id,coalesce(sum(greatest(coalesce(a.final_amount_cents,0),0)::bigint+
 CASE WHEN lower(coalesce(a.application_kind,'')) IN ('new','renewal')
 THEN greatest(coalesce(a.discount_reimbursement_cents_snapshot,0),0) ELSE 0 END),0) AS amount
 FROM periods p CROSS JOIN bounds b LEFT JOIN public.bgm_end_of_day_paid_applications a
 ON a.enrollment_gym_id=p.id
 AND a.payment_business_date BETWEEN coalesce((p.cutoff AT TIME ZONE 'Europe/Malta')::date,b.d) AND b.d
 AND (p.cutoff IS NULL OR coalesce(a.payment_received_at,a.activated_at,a.submitted_at)>p.cutoff)
 GROUP BY p.id
), open_bar AS (
 SELECT p.id,coalesce(sum(greatest(coalesce(i.line_total_cents,0),0)::bigint),0) AS amount
 FROM periods p CROSS JOIN bounds b
 LEFT JOIN LATERAL (
 SELECT o.id,o.locked_at,o.updated_at FROM public.bgm_operational_orders o
 WHERE o.gym_id=p.id AND o.order_type='bar' AND o.is_daily_sheet
 ORDER BY o.updated_at DESC NULLS LAST,o.id DESC LIMIT 1
 ) o ON true
 LEFT JOIN public.bgm_operational_order_items i ON i.order_id=o.id AND o.locked_at IS NULL
 AND (p.cutoff IS NULL OR o.updated_at>=p.cutoff)
 GROUP BY p.id
), finance AS (
 SELECT c.id, jsonb_build_object(
 'todayCents',c.today_closed+op.amount+ob.amount,
 'monthCents',c.month_closed+op.amount+ob.amount,
 'yearCents',c.year_closed+op.amount+ob.amount,
 'firstReportDate',c.first_day,
 'previousCents',CASE WHEN c.first_day IS NOT NULL AND c.compare_start<=b.prior_end
 THEN c.prior_amount ELSE NULL END,
 'comparisonCurrentCents',CASE WHEN c.first_day IS NOT NULL AND c.compare_start<=b.prior_end
 THEN c.current_comparable ELSE NULL END,
 'previousFrom',CASE WHEN c.prior_amount IS NOT NULL THEN c.compare_start ELSE NULL END,
 'previousThrough',CASE WHEN c.prior_amount IS NOT NULL THEN b.prior_end ELSE NULL END,
 'comparisonFrom',CASE WHEN c.prior_amount IS NOT NULL THEN c.current_compare_start ELSE NULL END,
 'comparisonThrough',CASE WHEN c.prior_amount IS NOT NULL THEN b.d-1 ELSE NULL END
 ) AS payload
 FROM closed c JOIN open_payments op ON op.id=c.id JOIN open_bar ob ON ob.id=c.id CROSS JOIN bounds b
)
SELECT jsonb_build_object('generatedAt',b.ts,'businessDate',b.d,'financeIncluded',p_finance,
 'gyms',coalesce((SELECT jsonb_agg(jsonb_build_object('id',g.id,'name',g.name,
 'checkins',coalesce(v.today_visits,0),'activity',a.activity,'finance',f.payload) ORDER BY g.name,g.id)
 FROM gyms g JOIN graph a ON a.id=g.id LEFT JOIN visits v ON v.gym_id=g.id LEFT JOIN finance f ON f.id=g.id),'[]'::jsonb))
FROM bounds b;
$$;
REVOKE ALL ON FUNCTION public.bgm_live_performance_snapshot(boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bgm_live_performance_snapshot(boolean) TO service_role;
