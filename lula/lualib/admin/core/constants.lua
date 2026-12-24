-- lualib/admin/core/constants.lua — lula_admin 协议常量
--
-- 跨模块共享的协议/领域常量统一放这里, 避免 service/http/repo 各自复制字面量导致漂移。
-- Cookie 名/路径属于前后端契约与领域逻辑共用常量, 放 core 层避免 service → http 反向依赖。
-- 权限码与系统设置键/默认值需与 sql/seed.sql 保持同步。
-- 用法: local Constants = require "admin.core.constants"

local Constants = {
  -- 协议 / Cookie
  COOKIE_SID = 'lula_admin_sid',
  COOKIE_STATE = 'lula_admin_login_state',
  COOKIE_STATE_PATH = '/api/admin',

  -- 内置权限码 (与 sql/seed.sql 保持一致)
  PERM_MENU_HOME = 'menu:home',
  PERM_DASHBOARD_VIEW = 'dashboard:view',

  -- 登录 Challenge 有效期 (秒): DB expires_at 与 state Cookie max-age 共用
  CHALLENGE_TTL = 300,

  -- 系统设置键与默认值 (与 sql/seed.sql 保持一致)
  SETTING_SITE_NAME = 'site_name',
  SETTING_SITE_ANNOUNCEMENT = 'site_announcement',
  SETTING_PAGE_SIZE = 'page_size',
  DEFAULT_SITE_NAME = 'Lula Admin',
  DEFAULT_SITE_ANNOUNCEMENT = '',
  DEFAULT_PAGE_SIZE = '10',

  -- 分页默认/上限与 page_size 设置范围
  PAGE_DEFAULT = 10,
  PAGE_MAX = 100,
  PAGE_SIZE_MIN = 5,
  PAGE_SIZE_MAX = 100,

  -- 验证码默认参数
  CAPTCHA_DEFAULT_ENABLED = true,
  CAPTCHA_DEFAULT_LENGTH = 4,
  CAPTCHA_DEFAULT_WIDTH = 120,
  CAPTCHA_DEFAULT_HEIGHT = 40,
  CAPTCHA_DEFAULT_LEGACY = true,
}

return Constants
