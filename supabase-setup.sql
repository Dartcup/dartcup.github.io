-- Dart-Turnier: Datenbank einrichten
-- Im Supabase-Dashboard unter "SQL Editor" einfügen und auf "Run" tippen.
-- Darf mehrfach ausgeführt werden; vorhandene Daten bleiben erhalten.

create extension if not exists pgcrypto with schema extensions;

-- Alle Turnierdaten: ein Dokument pro Pfad (z. B. tournaments/abc/matches/r0m1)
create table if not exists public.docs (
  path text primary key,
  coll text not null,
  tid text,
  data jsonb not null,
  updated_at timestamptz not null default now()
);
create index if not exists docs_coll on public.docs (coll);
create index if not exists docs_tid on public.docs (tid);
alter table public.docs enable row level security;
alter table public.docs replica identity full;
drop policy if exists "Alle duerfen lesen" on public.docs;
create policy "Alle duerfen lesen" on public.docs for select to anon, authenticated using (true);
revoke insert, update, delete on public.docs from anon, authenticated;
grant usage on schema public to anon, authenticated;
grant select on public.docs to anon, authenticated;

-- Geheimes: Passwort der Turnierleitung und Zugangsschluessel der Geraete (fuer niemanden lesbar)
create table if not exists public.secrets (k text primary key, v text not null);
alter table public.secrets enable row level security;
revoke all on public.secrets from anon, authenticated;

create table if not exists public.sessions (
  token text primary key,
  kind text not null,              -- 'admin' oder 'device'
  tid text,
  device_id text,
  approved boolean not null default false,
  created_at timestamptz not null default now()
);
alter table public.sessions enable row level security;
revoke all on public.sessions from anon, authenticated;

-- Live-Updates einschalten
do $$ begin
  alter publication supabase_realtime add table public.docs;
exception when duplicate_object then null; end $$;

-- ---------- Hilfsfunktionen ----------
create or replace function public._tok() returns text language sql volatile
set search_path = public, extensions as $$ select encode(gen_random_bytes(24), 'hex') $$;

create or replace function public._is_admin(p_tok text) returns boolean language sql stable security definer
set search_path = public, extensions as $$
  select exists(select 1 from sessions where token = p_tok and kind = 'admin') $$;

create or replace function public._coll(p_path text) returns text language sql immutable as $$
  select regexp_replace(p_path, '/[^/]+$', '') $$;

create or replace function public._tid(p_path text) returns text language sql immutable as $$
  select case when p_path like 'tournaments/%' then split_part(p_path, '/', 2) end $$;

-- ---------- Turnierleitung ----------
create or replace function public.admin_exists() returns boolean language sql stable security definer
set search_path = public, extensions as $$ select exists(select 1 from secrets where k = 'admin_pw') $$;

create or replace function public.admin_setup(p_pw text) returns text language plpgsql volatile security definer
set search_path = public, extensions as $$
declare t text;
begin
  if exists(select 1 from secrets where k = 'admin_pw') then raise exception 'Passwort ist bereits festgelegt'; end if;
  if length(coalesce(p_pw, '')) < 6 then raise exception 'Mindestens 6 Zeichen'; end if;
  insert into secrets values ('admin_pw', crypt(p_pw, gen_salt('bf', 10)));
  t := _tok(); insert into sessions(token, kind, approved) values (t, 'admin', true);
  return t;
end $$;

create or replace function public.admin_login(p_pw text) returns text language plpgsql volatile security definer
set search_path = public, extensions as $$
declare h text; t text;
begin
  select v into h from secrets where k = 'admin_pw';
  if h is null or crypt(coalesce(p_pw, ''), h) <> h then perform pg_sleep(1); return null; end if;
  t := _tok(); insert into sessions(token, kind, approved) values (t, 'admin', true);
  return t;
end $$;

create or replace function public.admin_check(p_tok text) returns boolean language sql stable security definer
set search_path = public, extensions as $$ select _is_admin(p_tok) $$;

create or replace function public.admin_change_pw(p_tok text, p_pw text) returns text language plpgsql volatile security definer
set search_path = public, extensions as $$
declare t text;
begin
  if not _is_admin(p_tok) then raise exception 'Nicht als Turnierleitung angemeldet'; end if;
  if length(coalesce(p_pw, '')) < 6 then raise exception 'Mindestens 6 Zeichen'; end if;
  update secrets set v = crypt(p_pw, gen_salt('bf', 10)) where k = 'admin_pw';
  delete from sessions where kind = 'admin';
  t := _tok(); insert into sessions(token, kind, approved) values (t, 'admin', true);
  return t;
end $$;

create or replace function public.admin_logout(p_tok text) returns void language sql volatile security definer
set search_path = public, extensions as $$ delete from sessions where token = p_tok and kind = 'admin' $$;

-- ---------- Scoring-Geraete ----------
-- Ein Geraet meldet sich an und wartet, bis die Turnierleitung es freigibt.
create or replace function public.device_join(p_tid text) returns json language plpgsql volatile security definer
set search_path = public, extensions as $$
declare t text; d text; pend int;
begin
  if not exists(select 1 from docs where path = 'tournaments/' || p_tid) then raise exception 'Turnier nicht gefunden'; end if;
  select count(*) into pend from sessions where kind = 'device' and tid = p_tid and not approved;
  if pend >= 20 then raise exception 'Zu viele wartende Geraete. Bitte die Turnierleitung fragen.'; end if;
  t := _tok(); d := substr(_tok(), 1, 10);
  insert into sessions(token, kind, tid, device_id, approved) values (t, 'device', p_tid, d, false);
  insert into docs(path, coll, tid, data) values (
    'tournaments/' || p_tid || '/devices/' || d, 'tournaments/' || p_tid || '/devices', p_tid,
    jsonb_build_object('id', d, 'name', 'Neues Gerät', 'pending', true,
      'seen', (extract(epoch from now()) * 1000)::bigint, 'joined', (extract(epoch from now()) * 1000)::bigint));
  return json_build_object('token', t, 'id', d);
end $$;

create or replace function public.device_approve(p_tok text, p_tid text, p_dev text, p_name text) returns void language plpgsql volatile security definer
set search_path = public, extensions as $$
begin
  if not _is_admin(p_tok) then raise exception 'Nicht als Turnierleitung angemeldet'; end if;
  update sessions set approved = true where kind = 'device' and tid = p_tid and device_id = p_dev;
  update docs set data = (data - 'pending') || jsonb_build_object('name', left(coalesce(nullif(trim(p_name), ''), 'Board'), 30)), updated_at = now()
    where path = 'tournaments/' || p_tid || '/devices/' || p_dev;
end $$;

-- ---------- Schreiben ----------
-- p_data = null loescht das Dokument. p_merge = true ergaenzt nur die angegebenen Felder.
create or replace function public.write_doc(p_tok text, p_path text, p_data jsonb, p_merge boolean default false) returns void language plpgsql volatile security definer
set search_path = public, extensions as $$
declare s sessions; adm boolean; t text := _tid(p_path); cur jsonb; nd jsonb;
begin
  if p_path !~ '^tournaments/[A-Za-z0-9_-]+(/(matches|devices)/[A-Za-z0-9_-]+)?$' then raise exception 'Ungueltiger Pfad'; end if;
  adm := _is_admin(p_tok);
  if not adm then
    select * into s from sessions where token = p_tok and kind = 'device' and approved;
    if s.token is null then raise exception 'Dieses Geraet ist nicht freigegeben'; end if;
    if s.tid is distinct from t then raise exception 'Falsches Turnier'; end if;
    if p_path = 'tournaments/' || t || '/devices/' || s.device_id then
      -- ein Geraet darf an sich selbst nur "zuletzt gesehen" aendern
      if p_data is null or not (p_data ? 'seen') then raise exception 'Nicht erlaubt'; end if;
      update docs set data = data || jsonb_build_object('seen', p_data->'seen'), updated_at = now() where path = p_path;
      return;
    end if;
    if p_path not like 'tournaments/' || t || '/matches/%' then raise exception 'Nur die Turnierleitung darf das aendern'; end if;
  end if;
  if p_data is null then
    delete from docs where path = p_path;
    if adm and p_path like 'tournaments/%/devices/%' then delete from sessions where kind = 'device' and device_id = split_part(p_path, '/', 4); end if;
    if adm and p_path ~ '^tournaments/[^/]+$' then delete from sessions where kind = 'device' and tid = t; end if;
    return;
  end if;
  select data into cur from docs where path = p_path;
  nd := case when p_merge and cur is not null then cur || p_data else p_data end;
  if not adm and p_path like '%/devices/%' then raise exception 'Nicht erlaubt'; end if;
  insert into docs(path, coll, tid, data, updated_at) values (p_path, _coll(p_path), t, nd, now())
    on conflict (path) do update set data = excluded.data, updated_at = now();
end $$;

-- Nur diese Funktionen sind von aussen aufrufbar
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.admin_exists(), public.admin_setup(text), public.admin_login(text), public.admin_check(text),
  public.admin_change_pw(text, text), public.admin_logout(text), public.device_join(text),
  public.device_approve(text, text, text, text), public.write_doc(text, text, jsonb, boolean) to anon, authenticated;

-- Passwort vergessen? Diese Zeile allein ausfuehren, danach in der App neu festlegen:
-- delete from public.secrets where k = 'admin_pw'; delete from public.sessions where kind = 'admin';
