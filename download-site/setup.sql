insert into storage.buckets (id, name, public, allowed_mime_types)
values (
  'scholarsync-apk-releases',
  'scholarsync-apk-releases',
  true,
  array['application/vnd.android.package-archive', 'application/json']
)
on conflict (id) do nothing;

create table if not exists public.apk_download_requests (
  id uuid primary key default gen_random_uuid(),
  email text not null
    check (
      email = lower(btrim(email))
      and char_length(email) between 6 and 254
      and email ~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$'
    ),
  release_version text not null
    check (release_version ~ '^[A-Za-z0-9][A-Za-z0-9.+_-]{0,31}$'),
  created_at timestamptz not null default now()
);

create index if not exists apk_download_requests_created_at_idx
  on public.apk_download_requests (created_at desc);

alter table public.apk_download_requests enable row level security;
revoke all on public.apk_download_requests from public, anon, authenticated;
grant insert (email, release_version) on public.apk_download_requests to anon, authenticated;
grant select on public.apk_download_requests to anon, authenticated;

drop policy if exists scholarsync_download_request_submit on public.apk_download_requests;
create policy scholarsync_download_request_submit
on public.apk_download_requests
for insert
to anon, authenticated
with check (true);

-- Firebase JWTs without the authenticated role claim may use anon; the verified-email checks still limit admin access.
drop policy if exists scholarsync_download_request_admin_select on public.apk_download_requests;
create policy scholarsync_download_request_admin_select
on public.apk_download_requests
for select
to anon, authenticated
using (
  lower(coalesce(auth.jwt() ->> 'email', '')) = 'nikmahant5@gmail.com'
  and coalesce(auth.jwt() ->> 'email_verified', 'false') = 'true'
);

drop policy if exists scholarsync_apk_release_admin_select on storage.objects;
create policy scholarsync_apk_release_admin_select
on storage.objects
for select
to anon, authenticated
using (
  bucket_id = 'scholarsync-apk-releases'
  and lower(coalesce(auth.jwt() ->> 'email', '')) = 'nikmahant5@gmail.com'
  and coalesce(auth.jwt() ->> 'email_verified', 'false') = 'true'
);

drop policy if exists scholarsync_apk_release_admin_insert on storage.objects;
create policy scholarsync_apk_release_admin_insert
on storage.objects
for insert
to anon, authenticated
with check (
  bucket_id = 'scholarsync-apk-releases'
  and lower(coalesce(auth.jwt() ->> 'email', '')) = 'nikmahant5@gmail.com'
  and coalesce(auth.jwt() ->> 'email_verified', 'false') = 'true'
);

drop policy if exists scholarsync_apk_release_admin_update on storage.objects;
create policy scholarsync_apk_release_admin_update
on storage.objects
for update
to anon, authenticated
using (
  bucket_id = 'scholarsync-apk-releases'
  and lower(coalesce(auth.jwt() ->> 'email', '')) = 'nikmahant5@gmail.com'
  and coalesce(auth.jwt() ->> 'email_verified', 'false') = 'true'
)
with check (
  bucket_id = 'scholarsync-apk-releases'
  and lower(coalesce(auth.jwt() ->> 'email', '')) = 'nikmahant5@gmail.com'
  and coalesce(auth.jwt() ->> 'email_verified', 'false') = 'true'
);

