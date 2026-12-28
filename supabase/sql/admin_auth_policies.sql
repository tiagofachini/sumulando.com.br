-- Painel admin com login real (Supabase Auth).
-- Admin = usuário com app_metadata.role = 'admin' (só o service role altera app_metadata).
-- Idempotente: pode rodar mais de uma vez.

CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = public
AS $$
  SELECT coalesce((auth.jwt() -> 'app_metadata' ->> 'role') = 'admin', false);
$$;
GRANT EXECUTE ON FUNCTION public.is_admin() TO anon, authenticated;

-- Troca "qualquer usuário logado" por "admin" nas políticas de gestão.
DROP POLICY IF EXISTS "Admins can manage sumulas" ON public.sumulas;
CREATE POLICY "Admins can manage sumulas" ON public.sumulas FOR ALL TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Admins can manage topicos" ON public.topicos;
CREATE POLICY "Admins can manage topicos" ON public.topicos FOR ALL TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Admins can manage sumula_topicos" ON public.sumula_topicos;
CREATE POLICY "Admins can manage sumula_topicos" ON public.sumula_topicos FOR ALL TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Admins can manage tribunais" ON public.tribunais;
CREATE POLICY "Admins can manage tribunais" ON public.tribunais FOR ALL TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Admins can manage institutional pages" ON public.institutional_pages;
CREATE POLICY "Admins can manage institutional pages" ON public.institutional_pages FOR ALL TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Allow authenticated users to manage FAQs" ON public.faqs;
DROP POLICY IF EXISTS "Admins can manage FAQs" ON public.faqs;
CREATE POLICY "Admins can manage FAQs" ON public.faqs FOR ALL TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Admins can manage all feedbacks" ON public.feedbacks;
CREATE POLICY "Admins can manage all feedbacks" ON public.feedbacks FOR ALL TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "Admins can delete comments" ON public.comments;
CREATE POLICY "Admins can delete comments" ON public.comments FOR DELETE TO authenticated USING (public.is_admin());

-- RPCs do painel: só admin executa (checagem dentro da função, que é SECURITY DEFINER).
CREATE OR REPLACE FUNCTION public.delete_subscriber(p_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  DELETE FROM subscriber_sumulas WHERE subscriber_id = p_id;
  DELETE FROM subscriber_topicos WHERE subscriber_id = p_id;
  DELETE FROM subscribers WHERE id = p_id;
END; $$;

CREATE OR REPLACE FUNCTION public.get_feedback_stats()
RETURNS json LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE result json;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT json_build_object(
    'novo',      COUNT(*) FILTER (WHERE status = 'novo'),
    'lido',      COUNT(*) FILTER (WHERE status = 'lido'),
    'resolvido', COUNT(*) FILTER (WHERE status = 'resolvido')
  ) INTO result FROM feedbacks;
  RETURN result;
END; $$;

CREATE OR REPLACE FUNCTION public.search_feedbacks(p_search_term text DEFAULT ''::text, p_status text DEFAULT 'all'::text)
 RETURNS TABLE(id uuid, content text, status text, created_at timestamp with time zone, sumula_id uuid, sumula_title text, sumula_slug text, faq_id uuid, faq_question text)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  RETURN QUERY
  SELECT f.id, f.content, f.status, f.created_at, f.sumula_id,
    s.title AS sumula_title, s.slug AS sumula_slug, f.faq_id, fa.question AS faq_question
  FROM feedbacks f
  LEFT JOIN sumulas s  ON s.id  = f.sumula_id
  LEFT JOIN faqs   fa ON fa.id = f.faq_id
  WHERE (p_status = 'all' OR f.status = p_status)
    AND (p_search_term = ''
      OR f.content   ILIKE '%' || p_search_term || '%'
      OR s.title     ILIKE '%' || p_search_term || '%'
      OR fa.question ILIKE '%' || p_search_term || '%')
  ORDER BY f.created_at DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.search_subscribers(p_search_term text DEFAULT ''::text, p_sumula_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 100, p_offset integer DEFAULT 0)
 RETURNS TABLE(id uuid, name text, email text, whatsapp text, created_at timestamp with time zone, sumulas json, total_count bigint)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
  v_total bigint;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT COUNT(*) INTO v_total
  FROM subscribers s
  WHERE (p_search_term = ''
     OR s.name     ILIKE '%' || p_search_term || '%'
     OR s.email    ILIKE '%' || p_search_term || '%'
     OR s.whatsapp ILIKE '%' || p_search_term || '%')
    AND (p_sumula_id IS NULL OR EXISTS (
      SELECT 1 FROM subscriber_sumulas ss WHERE ss.subscriber_id = s.id AND ss.sumula_id = p_sumula_id));

  RETURN QUERY
  SELECT s.id, s.name, s.email, s.whatsapp, s.created_at,
    COALESCE((SELECT json_agg(json_build_object('id', sm.id, 'title', sm.title) ORDER BY sm.title)
       FROM subscriber_sumulas ss JOIN sumulas sm ON sm.id = ss.sumula_id
       WHERE ss.subscriber_id = s.id), '[]'::json) AS sumulas,
    v_total
  FROM subscribers s
  WHERE (p_search_term = ''
     OR s.name     ILIKE '%' || p_search_term || '%'
     OR s.email    ILIKE '%' || p_search_term || '%'
     OR s.whatsapp ILIKE '%' || p_search_term || '%')
    AND (p_sumula_id IS NULL OR EXISTS (
      SELECT 1 FROM subscriber_sumulas ss WHERE ss.subscriber_id = s.id AND ss.sumula_id = p_sumula_id))
  ORDER BY s.created_at DESC
  LIMIT p_limit OFFSET p_offset;
END;
$function$;

-- Funções do painel liberadas para usuários logados (a checagem de admin está dentro de cada uma).
REVOKE EXECUTE ON FUNCTION public.search_subscribers(text, uuid, integer, integer) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.delete_subscriber(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.search_feedbacks(text, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.get_feedback_stats() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.search_subscribers(text, uuid, integer, integer) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.delete_subscriber(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.search_feedbacks(text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_feedback_stats() TO authenticated, service_role;
