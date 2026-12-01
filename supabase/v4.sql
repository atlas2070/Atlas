-- Atlas v4 : fil de discussion sur les signalements et les avis.
-- L'élève peut répondre à la réponse de l'équipe, l'équipe peut lui répondre à nouveau, etc.
-- À coller UNE FOIS dans Supabase → SQL Editor → New query → Run (après v2.sql). Peut être relancé sans danger.

create table if not exists public.messages(
  id         uuid primary key default gen_random_uuid(),
  kind       text not null check (kind in ('r','f')),          -- r = signalement (reports), f = avis (feedback)
  parent_id  uuid not null,                                    -- id du signalement ou de l'avis
  user_id    uuid default auth.uid() references auth.users(id) on delete set null,
  equipe     boolean not null default false,                   -- vrai = message de l'équipe Atlas
  message    text not null check (length(message) between 1 and 2000),
  created_at timestamptz not null default now());
alter table public.messages enable row level security;
create index if not exists messages_parent on public.messages(parent_id, created_at);

-- Vrai si le signalement / l'avis appartient à la personne connectée.
create or replace function public.owns_thread(k text, pid uuid) returns boolean
  language sql stable security definer set search_path = public as $$
  select case k
    when 'r' then exists(select 1 from public.reports  where id = pid and user_id = auth.uid())
    when 'f' then exists(select 1 from public.feedback where id = pid and user_id = auth.uid())
    else false end $$;
revoke all on function public.owns_thread(text, uuid) from public;
grant execute on function public.owns_thread(text, uuid) to authenticated;

-- Aucun message ne peut être modifié ni supprimé depuis le site.
revoke all on table public.messages from anon, authenticated;
grant select, insert on table public.messages to authenticated;

drop policy if exists "fil : lecture" on public.messages;
drop policy if exists "fil : ajout"   on public.messages;
-- L'auteur voit le fil de ses propres envois ; un admin voit tout.
create policy "fil : lecture" on public.messages for select to authenticated
  using (public.is_admin() or (public.is_member() and public.owns_thread(kind, parent_id)));
-- Un admin écrit au nom de l'équipe ; l'auteur répond seulement sur ses propres envois.
create policy "fil : ajout" on public.messages for insert to authenticated
  with check (user_id = auth.uid() and (
    (equipe and public.is_admin())
    or (not equipe and public.is_member() and public.owns_thread(kind, parent_id))));

-- Les réponses déjà envoyées (ancienne colonne « reponse ») deviennent le premier message de l'équipe.
insert into public.messages(kind, parent_id, user_id, equipe, message, created_at)
  select 'r', r.id, null, true, r.reponse, coalesce(r.repondu_at, r.created_at) from public.reports r
  where r.reponse is not null and length(r.reponse) > 0
    and not exists(select 1 from public.messages m where m.parent_id = r.id);
insert into public.messages(kind, parent_id, user_id, equipe, message, created_at)
  select 'f', f.id, null, true, f.reponse, coalesce(f.repondu_at, f.created_at) from public.feedback f
  where f.reponse is not null and length(f.reponse) > 0
    and not exists(select 1 from public.messages m where m.parent_id = f.id);
