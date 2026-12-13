-- =============================================================
-- Dog Walk Tracker — 每日日記與照片
--
-- 照片可以掛在三種紀錄上：一趟散步、一筆便便、或一則日記（沒出門也能記，
-- 例如吐了、皮膚紅、看醫生）。每張照片只屬於其中一個（photos_one_parent）。
--
-- 檔案放在私有的 Storage bucket「photos」，路徑固定是 {user_id}/{photo_id}.jpg，
-- RLS 依路徑第一層判斷是不是本人。id 都由 App 產生（見 docs/adr/0002），
-- 所以離線拍的照片可以先存本機，有網路時再用同一個 id 上傳。
--
-- 注意：刪除散步／便便／日記時，資料庫會用 ON DELETE CASCADE 清掉 photos 列，
-- 但 Storage 的檔案不會自動跟著刪——由 App 在刪除時另外刪檔，
-- 刪除帳號則由 delete-account 函式清掉整個 {user_id}/ 資料夾。
-- =============================================================

-- 日記 ---------------------------------------------------------
create table if not exists public.journal_entries (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users (id) on delete cascade,
  logged_at   timestamptz not null default now(),
  note        text,
  created_at  timestamptz not null default now()
);

create index if not exists journal_entries_user_logged_idx
  on public.journal_entries (user_id, logged_at desc);

alter table public.journal_entries enable row level security;
create policy "own_data" on public.journal_entries
  for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

-- 照片 ---------------------------------------------------------
create table if not exists public.photos (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references auth.users (id) on delete cascade,
  walk_id       uuid references public.walk_sessions (id) on delete cascade,
  poop_id       uuid references public.poop_logs (id) on delete cascade,
  journal_id    uuid references public.journal_entries (id) on delete cascade,
  storage_path  text not null,
  taken_at      timestamptz not null default now(),
  width         integer,
  height        integer,
  created_at    timestamptz not null default now(),
  constraint photos_one_parent check (num_nonnulls(walk_id, poop_id, journal_id) = 1)
);

create index if not exists photos_user_taken_idx on public.photos (user_id, taken_at desc);
create index if not exists photos_walk_idx on public.photos (walk_id);
create index if not exists photos_poop_idx on public.photos (poop_id);
create index if not exists photos_journal_idx on public.photos (journal_id);

alter table public.photos enable row level security;
create policy "own_data" on public.photos
  for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

-- Storage bucket ----------------------------------------------
-- 私有（public = false）：網頁版用 signed URL 顯示，App 用登入身分下載。
-- 單檔上限 5MB、只收 JPEG（App 會先縮圖壓成約 300KB，並去掉 EXIF 定位資訊）。
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('photos', 'photos', false, 5242880, array['image/jpeg'])
on conflict (id) do nothing;

create policy "photos_own_select" on storage.objects
  for select to authenticated
  using (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);

create policy "photos_own_insert" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);

-- upsert 重傳同一張照片時需要 update
create policy "photos_own_update" on storage.objects
  for update to authenticated
  using (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);

create policy "photos_own_delete" on storage.objects
  for delete to authenticated
  using (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);
