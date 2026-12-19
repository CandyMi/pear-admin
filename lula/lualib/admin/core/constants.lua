-- lualib/admin/core/constants.lua — lula_admin 协议常量
--
-- Cookie 名/路径属于前后端契约与领域逻辑共用常量, 放 core 层避免 service → http 反向依赖。
-- 用法: local Constants = require "admin.core.constants"

local Constants = {
  COOKIE_SID = 'lula_admin_sid',
  COOKIE_STATE = 'lula_admin_login_state',
  COOKIE_STATE_PATH = '/api/admin',
}

return Constants
