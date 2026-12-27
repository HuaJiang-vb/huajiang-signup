-- 建立兩個通知排程。排程密鑰不寫在這裡：執行時才從 Supabase Vault 的
-- `cron_secret` 讀出，必須與 Edge Function secrets 的 `CRON_SECRET` 相同。
-- 網址是華江排球的 Supabase 專案；複製到別的專案時要一併更換。
-- cron.schedule 以 job 名稱覆寫既有排程，所以重複執行是安全的。

-- 每分鐘：找 4～5 分鐘後開放報名的場次，以及開放滿 2 小時的臨打場次。
select cron.schedule(
  'notify-registration-open',
  '* * * * *',
  $job$
    select net.http_post(
      url := 'https://eegsmfuffphrvrtpnufe.supabase.co/functions/v1/notify-registration-open',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'cron_secret' limit 1)
      ),
      body := '{}'::jsonb,
      timeout_milliseconds := 30000
    )
  $job$
);

-- 每小時整點：候選場次以台灣時間的「日期＋小時」比對活動的提醒設定。
select cron.schedule(
  'notify-activity-reminder',
  '0 * * * *',
  $job$
    select net.http_post(
      url := 'https://eegsmfuffphrvrtpnufe.supabase.co/functions/v1/notify-activity-reminder',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'cron_secret' limit 1)
      ),
      body := '{}'::jsonb,
      timeout_milliseconds := 30000
    )
  $job$
);
