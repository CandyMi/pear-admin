-- lualib/admin/repo/auth.lua — 登录 Challenge / 会话 / 登录审计数据访问 (Lua.Admin.Repo.Auth)
--
-- 覆盖 lula_admin_login_challenge / lula_admin_session / lula_admin_login_log。
-- session 只存 sha256(sid), 所有时间使用 UTC_TIMESTAMP(3)。
-- 用法: local AuthRepo = require "admin.repo.auth"; local repo = AuthRepo(db)

local Constants = require "admin.core.constants"
local class = require "class"

local SQL = {
  -- 登录 Challenge
  challenge_cleanup = 'DELETE FROM lula_admin_login_challenge WHERE expires_at < UTC_TIMESTAMP(3)',
  challenge_insert = 'INSERT INTO lula_admin_login_challenge (lula_nonce, lula_state_hash, expires_at) VALUES (?, ?, DATE_ADD(UTC_TIMESTAMP(3), INTERVAL ? SECOND))',
  challenge_consume = 'UPDATE lula_admin_login_challenge SET used_at = UTC_TIMESTAMP(3) WHERE lula_nonce = ? AND lula_state_hash = ? AND used_at IS NULL AND expires_at > UTC_TIMESTAMP(3)',
  challenge_delete = 'DELETE FROM lula_admin_login_challenge WHERE lula_nonce = ?',
  challenge_state_select = 'SELECT lula_state_hash FROM lula_admin_login_challenge WHERE lula_nonce = ? AND used_at IS NULL AND expires_at > UTC_TIMESTAMP(3) LIMIT 1',

  -- 会话 (鉴权 JOIN 账号, 要求会话未撤销未过期且账号启用)
  session_insert = 'INSERT INTO lula_admin_session (lula_sid_hash, user_id, ip, user_agent, expires_at) VALUES (?, ?, ?, ?, DATE_ADD(UTC_TIMESTAMP(3), INTERVAL ? SECOND))',
  session_user_select = [[SELECT s.user_id AS user_id, u.id AS id, u.username AS username, u.nickname AS nickname,
       u.avatar AS avatar, u.email AS email
  FROM lula_admin_session s
  JOIN lula_admin_user u ON u.id = s.user_id
 WHERE s.lula_sid_hash = ?
   AND s.revoked_at IS NULL
   AND s.expires_at > UTC_TIMESTAMP(3)
   AND u.status = 1
 LIMIT 1]],
  session_renew = 'UPDATE lula_admin_session SET last_seen_at = UTC_TIMESTAMP(3), expires_at = DATE_ADD(UTC_TIMESTAMP(3), INTERVAL ? SECOND) WHERE lula_sid_hash = ? AND revoked_at IS NULL',
  session_revoke = 'UPDATE lula_admin_session SET revoked_at = UTC_TIMESTAMP(3) WHERE lula_sid_hash = ? AND revoked_at IS NULL',
  revoke_user_sessions = 'UPDATE lula_admin_session SET revoked_at = UTC_TIMESTAMP(3) WHERE user_id = ? AND revoked_at IS NULL',
  revoke_user_sessions_keep = 'UPDATE lula_admin_session SET revoked_at = UTC_TIMESTAMP(3) WHERE user_id = ? AND revoked_at IS NULL AND lula_sid_hash <> ?',
  revoke_all_sessions = 'UPDATE lula_admin_session SET revoked_at = UTC_TIMESTAMP(3) WHERE revoked_at IS NULL',
  revoke_all_sessions_keep = 'UPDATE lula_admin_session SET revoked_at = UTC_TIMESTAMP(3) WHERE revoked_at IS NULL AND lula_sid_hash <> ?',
  cleanup_sessions = 'DELETE FROM lula_admin_session WHERE expires_at < UTC_TIMESTAMP(3) OR revoked_at IS NOT NULL',

  -- 登录日志
  login_log_insert = 'INSERT INTO lula_admin_login_log (user_id, username, ip, user_agent, result, reason) VALUES (?, ?, ?, ?, ?, ?)',
}

---@class Lua.Admin.Repo.Auth
---@field db Lua.Admin.Db @数据库封装 (或实现相同接口的 fake db)
local Auth = class.class('Lua.Admin.Repo.Auth')

---comment 构造
---@param db Lua.Admin.Db
function Auth:ctor(db)
  self.db = db
end

---comment 清理已过期的 challenge (过期即不可用, 不再保留窗口)
---@return table? result, string? err
function Auth:cleanup_challenges()
  return self.db:execute(SQL.challenge_cleanup)
end

---comment 创建登录 challenge (默认 Constants.CHALLENGE_TTL 秒有效)
---@param nonce string
---@param state_hash string @state 摘要 (启用图形验证码时同时绑定验证码摘要)
---@param ttl? integer @有效期秒数 (默认 Constants.CHALLENGE_TTL)
---@return table? result, string? err
function Auth:create_challenge(nonce, state_hash, ttl)
  return self.db:execute(SQL.challenge_insert, nonce, state_hash, ttl or Constants.CHALLENGE_TTL)
end

---comment 查询未消费且未过期 challenge 的 state 哈希 (启用图形验证码时先读取再原子消费)
---@param nonce string
---@return table? rows, string? err
function Auth:find_challenge_state(nonce)
  return self.db:query(SQL.challenge_state_select, nonce)
end

---comment 删除指定 challenge (主动刷新验证码时作废旧记录)
---@param nonce string
---@return table? result, string? err
function Auth:delete_challenge(nonce)
  return self.db:execute(SQL.challenge_delete, nonce)
end

---comment 原子消费 challenge (affected_rows=1 表示成功)
---@param nonce string
---@param state_hash string
---@return table? result, string? err
function Auth:consume_challenge(nonce, state_hash)
  return self.db:execute(SQL.challenge_consume, nonce, state_hash)
end

---comment 创建会话 (ttl 秒后过期)
---@param sid_hash string
---@param user_id integer
---@param ip string
---@param user_agent string
---@param ttl integer
---@return table? result, string? err
function Auth:create_session(sid_hash, user_id, ip, user_agent, ttl)
  return self.db:execute(SQL.session_insert, sid_hash, user_id, ip, user_agent, ttl)
end

---comment 按 sid 哈希查询有效会话关联的账号信息
---@param sid_hash string
---@return table? rows, string? err
function Auth:find_session_user(sid_hash)
  return self.db:query(SQL.session_user_select, sid_hash)
end

---comment 会话滑动续期
---@param sid_hash string
---@param ttl integer
---@return table? result, string? err
function Auth:renew_session(sid_hash, ttl)
  return self.db:execute(SQL.session_renew, ttl, sid_hash)
end

---comment 注销会话 (幂等)
---@param sid_hash string
---@return table? result, string? err
function Auth:revoke_session(sid_hash)
  return self.db:execute(SQL.session_revoke, sid_hash)
end

---comment 吊销指定用户的全部会话 (保留当前会话哈希可选)
---@param user_id integer
---@param keep_sid_hash? string
---@return table? result, string? err
function Auth:revoke_user_sessions(user_id, keep_sid_hash)
  if type(keep_sid_hash) == 'string' and keep_sid_hash ~= '' then
    return self.db:execute(SQL.revoke_user_sessions_keep, user_id, keep_sid_hash)
  end
  return self.db:execute(SQL.revoke_user_sessions, user_id)
end

---comment 吊销全部会话 (保留当前会话哈希可选)
---@param keep_sid_hash? string
---@return table? result, string? err
function Auth:revoke_all_sessions(keep_sid_hash)
  if type(keep_sid_hash) == 'string' and keep_sid_hash ~= '' then
    return self.db:execute(SQL.revoke_all_sessions_keep, keep_sid_hash)
  end
  return self.db:execute(SQL.revoke_all_sessions)
end

---comment 清理过期/已撤销会话
---@return table? result, string? err
function Auth:cleanup_sessions()
  return self.db:execute(SQL.cleanup_sessions)
end

---comment 写登录审计日志
---@param user_id integer|nil
---@param username string @已截断
---@param ip string
---@param user_agent string
---@param result integer @1=成功 0=失败
---@param reason string @原因码
---@return table? result, string? err
function Auth:log_login(user_id, username, ip, user_agent, result, reason)
  return self.db:execute(SQL.login_log_insert, user_id, username, ip, user_agent, result, reason)
end

return class.module('Lua.Admin.Repo.Auth', Auth)
