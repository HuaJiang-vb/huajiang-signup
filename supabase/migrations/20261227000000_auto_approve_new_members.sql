-- 暫時停用會員審核：新會員建立時自動核准。
-- 所有檢查 approved_at 的 RPC 與 Edge Function 都保持原樣，
-- 之後要恢復審核，只需要新增 migration 執行：
--   alter table public.members alter column approved_at drop default;
alter table public.members alter column approved_at set default now();

update public.members set approved_at = now() where approved_at is null;
