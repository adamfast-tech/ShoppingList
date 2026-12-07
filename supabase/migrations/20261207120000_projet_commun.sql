-- FreshList : déménagement vers le projet Supabase commun
-- (celui de l'Académie, d'Arcane Surge, etc. : un seul compte pour toutes les apps).
-- Appliquée sur le projet commun le 07/12/2026.
--
-- Convention du projet commun : chaque app préfixe ses tables et fonctions
-- (arcane_*, xolair_*, tagalog_*…). FreshList utilise donc shopping_*.
-- La table `profiles` est partagée par toutes les apps (id, username) :
-- l'email et le prénom sont lus directement dans auth.users.

-- ─── Tables ───────────────────────────────────────────────────────────────
create table public.shopping_lists (
  id            uuid primary key default gen_random_uuid(),
  owner_id      uuid references auth.users(id) on delete cascade,
  name          text not null,
  emoji         text default '🛒',
  item_count    integer default 0,
  checked_count integer default 0,
  created_at    timestamptz default now()
);
comment on table public.shopping_lists is 'FreshList : listes de courses (propriétaire = owner_id).';

create table public.shopping_items (
  id         uuid primary key default gen_random_uuid(),
  list_id    uuid references public.shopping_lists(id) on delete cascade,
  name       text not null,
  qty        integer default 1,
  category   text default 'Autre',
  checked    boolean default false,
  created_at timestamptz default now()
);
comment on table public.shopping_items is 'FreshList : articles d''une liste.';

create table public.shopping_collaborators (
  id      uuid primary key default gen_random_uuid(),
  list_id uuid references public.shopping_lists(id) on delete cascade,
  user_id uuid references auth.users(id) on delete cascade,
  unique (list_id, user_id)
);
comment on table public.shopping_collaborators is 'FreshList : personnes avec qui une liste est partagée.';

create index shopping_lists_owner_id_idx         on public.shopping_lists (owner_id);
create index shopping_items_list_id_idx          on public.shopping_items (list_id);
create index shopping_collaborators_user_id_idx  on public.shopping_collaborators (user_id);

-- ─── Règles d'accès (RLS) ─────────────────────────────────────────────────
alter table public.shopping_lists         enable row level security;
alter table public.shopping_items         enable row level security;
alter table public.shopping_collaborators enable row level security;

create policy shopping_lists_owner on public.shopping_lists
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

create policy shopping_lists_shared_read on public.shopping_lists
  for select to authenticated
  using (exists (select 1 from public.shopping_collaborators c
                 where c.list_id = shopping_lists.id and c.user_id = (select auth.uid())));

create policy shopping_items_access on public.shopping_items
  for all to authenticated
  using (
    exists (select 1 from public.shopping_lists l
            where l.id = shopping_items.list_id and l.owner_id = (select auth.uid()))
    or exists (select 1 from public.shopping_collaborators c
               where c.list_id = shopping_items.list_id and c.user_id = (select auth.uid()))
  );

create policy shopping_collab_select_self on public.shopping_collaborators
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy shopping_collab_insert_owner on public.shopping_collaborators
  for insert to authenticated
  with check (exists (select 1 from public.shopping_lists l
                      where l.id = shopping_collaborators.list_id and l.owner_id = (select auth.uid())));

create policy shopping_collab_delete_owner on public.shopping_collaborators
  for delete to authenticated
  using (exists (select 1 from public.shopping_lists l
                 where l.id = shopping_collaborators.list_id and l.owner_id = (select auth.uid())));

create policy shopping_collab_delete_self on public.shopping_collaborators
  for delete to authenticated
  using (user_id = (select auth.uid()));

-- ─── Fonctions (RPC) ──────────────────────────────────────────────────────
-- Trouver un compte par email (connecté uniquement, ne renvoie que l'id).
create function public.shopping_find_user_by_email(p_email text)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select u.id
  from auth.users u
  where (select auth.uid()) is not null
    and lower(u.email) = lower(trim(p_email))
  limit 1;
$$;

-- Collaborateurs des listes dont je suis propriétaire.
create function public.shopping_my_collaborators()
returns table (list_id uuid, user_id uuid, email text, full_name text)
language sql
stable
security definer
set search_path = ''
as $$
  select c.list_id, c.user_id, u.email::text,
         coalesce(nullif(u.raw_user_meta_data ->> 'full_name', ''), p.username)
  from public.shopping_collaborators c
  join public.shopping_lists l on l.id = c.list_id
  left join auth.users u on u.id = c.user_id
  left join public.profiles p on p.id = c.user_id
  where l.owner_id = (select auth.uid())
  order by u.email;
$$;

revoke all on function public.shopping_find_user_by_email(text) from public, anon;
revoke all on function public.shopping_my_collaborators()       from public, anon;
grant execute on function public.shopping_find_user_by_email(text) to authenticated;
grant execute on function public.shopping_my_collaborators()       to authenticated;

-- ─── Temps réel ───────────────────────────────────────────────────────────
alter publication supabase_realtime add table public.shopping_lists, public.shopping_items;
