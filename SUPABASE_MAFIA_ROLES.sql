-- Mafia role assignment (run after SUPABASE_MAFIA_SETUP.sql)
create table if not exists public.mafia_game_roles (
  game_id uuid not null references public.mafia_games(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('mafia','detective','doctor','villager')),
  assigned_at timestamptz not null default now(),
  primary key (game_id,user_id)
);
alter table public.mafia_game_roles enable row level security;
drop policy if exists "Players can view only their own Mafia role" on public.mafia_game_roles;
create policy "Players can view only their own Mafia role"
on public.mafia_game_roles for select to authenticated
using (auth.uid() = user_id);
revoke all on public.mafia_game_roles from anon, authenticated;
grant select on public.mafia_game_roles to authenticated;

create or replace function public.mafia_my_role(p_game_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select r.role
  from public.mafia_game_roles r
  where r.game_id = p_game_id
    and r.user_id = auth.uid()
  limit 1;
$$;
revoke all on function public.mafia_my_role(uuid) from public, anon;
grant execute on function public.mafia_my_role(uuid) to authenticated;

create or replace function public.mafia_start_game(p_game_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_host uuid;
  v_status text;
  v_max integer;
  v_count integer;
  v_mafia_count integer;
begin
  select g.host_id,g.status,g.max_players
    into v_host,v_status,v_max
  from public.mafia_games g
  where g.id = p_game_id
  for update;

  if not found then raise exception 'Game not found.'; end if;
  if auth.uid() is null or auth.uid() <> v_host then
    raise exception 'Only the host can start this game.';
  end if;
  if v_status <> 'waiting' then raise exception 'This game has already started.'; end if;

  select count(*) into v_count
  from public.mafia_players p where p.game_id = p_game_id;

  if v_count < 5 then raise exception 'At least 5 players are needed.'; end if;
  if v_count > v_max then raise exception 'The lobby is over its player limit.'; end if;

  v_mafia_count := case when v_count <= 6 then 1 when v_count <= 9 then 2 else 3 end;

  delete from public.mafia_game_roles where game_id = p_game_id;

  with shuffled as (
    select p.user_id,
           row_number() over (order by random()) as rn
    from public.mafia_players p
    where p.game_id = p_game_id
  )
  insert into public.mafia_game_roles(game_id,user_id,role)
  select p_game_id, s.user_id,
    case
      when s.rn <= v_mafia_count then 'mafia'
      when s.rn = v_mafia_count + 1 then 'detective'
      when s.rn = v_mafia_count + 2 then 'doctor'
      else 'villager'
    end
  from shuffled s;

  update public.mafia_games
  set status = 'in_progress'
  where id = p_game_id;
end;
$$;
revoke all on function public.mafia_start_game(uuid) from public, anon;
grant execute on function public.mafia_start_game(uuid) to authenticated;
