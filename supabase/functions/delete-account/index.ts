// 刪除帳號 — Supabase Edge Function（Deno）
//
// App Store 審查指南 5.1.1(v)：能在 App 內註冊帳號，就必須能在 App 內刪除帳號（見 docs/adr/0001）。
//
// 為什麼要一支後端函式：刪除 auth.users 的帳號需要 service role 權限，
// 而 service role key 絕不能放進 client。這裡先用呼叫者自己的 JWT 確認「是誰」，
// 再用 service role 只刪「這個人自己」。
//
// 資料清除不用另外寫：walk_sessions / poop_logs / ai_reports / dogs / subscriptions
// 的 user_id 都設了 references auth.users ON DELETE CASCADE，刪掉帳號就會一起清掉。

import { createClient } from 'npm:@supabase/supabase-js@2'
import { corsHeaders, fail, json } from '../_shared/cors.ts'

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (req.method !== 'POST') return fail('Method not allowed', 405)

  // ---- 1. 驗身分：用呼叫者的 JWT 問出他是誰 ----
  const authHeader = req.headers.get('Authorization')
  if (!authHeader) return fail('尚未登入', 401)

  const userClient = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_ANON_KEY')!,
    { global: { headers: { Authorization: authHeader } } },
  )
  const { data: { user }, error: userErr } = await userClient.auth.getUser()
  if (userErr || !user) return fail('尚未登入', 401)

  // ---- 2. 用 service role 刪除「這個使用者本人」 ----
  // SUPABASE_SERVICE_ROLE_KEY 由 Supabase 自動注入 Edge Function 環境，不需要手動設 secret。
  const admin = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    { auth: { persistSession: false, autoRefreshToken: false } },
  )
  const { error: deleteErr } = await admin.auth.admin.deleteUser(user.id)
  if (deleteErr) {
    console.error('[delete-account] deleteUser failed', user.id, deleteErr.message)
    return fail('刪除帳號失敗，請稍後再試', 500)
  }

  return json({ ok: true })
})
