GRANT ALL ON ALL TABLES IN SCHEMA public TO service_role;
ALTER TABLE public.clients ENABLE ROW LEVEL SECURITY; GRANT SELECT ON public.clients TO authenticated;
ALTER TABLE public.services ENABLE ROW LEVEL SECURITY; GRANT SELECT ON public.services TO authenticated;
ALTER TABLE public.staff ENABLE ROW LEVEL SECURITY; GRANT SELECT ON public.staff TO authenticated;
ALTER TABLE public.studios ENABLE ROW LEVEL SECURITY; GRANT SELECT ON public.studios TO authenticated;
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY; GRANT SELECT ON public.user_roles TO authenticated;
CREATE POLICY "Privileged members manage clients" ON public.clients AS PERMISSIVE FOR ALL TO authenticated USING (has_privileged_studio_access(( SELECT auth.uid() AS uid), studio_id)) WITH CHECK (has_privileged_studio_access(( SELECT auth.uid() AS uid), studio_id));
CREATE POLICY "Professionals read served clients" ON public.clients AS PERMISSIVE FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM appointments a
  WHERE ((a.client_id = clients.id) AND staff_owns_appointment(( SELECT auth.uid() AS uid), a.id)))));
CREATE POLICY "Members read services" ON public.services AS PERMISSIVE FOR SELECT TO authenticated USING (can_use_studio(( SELECT auth.uid() AS uid), studio_id));
CREATE POLICY "Members manage staff" ON public.staff AS PERMISSIVE FOR ALL TO authenticated USING (can_use_studio(( SELECT auth.uid() AS uid), studio_id)) WITH CHECK (can_use_studio(( SELECT auth.uid() AS uid), studio_id));
CREATE POLICY "Members manage own studio" ON public.studios AS PERMISSIVE FOR ALL TO authenticated USING (can_use_studio(( SELECT auth.uid() AS uid), id)) WITH CHECK (can_use_studio(( SELECT auth.uid() AS uid), id));
CREATE POLICY "Users view own roles" ON public.user_roles AS PERMISSIVE FOR SELECT TO authenticated USING ((user_id = ( SELECT auth.uid() AS uid)));

