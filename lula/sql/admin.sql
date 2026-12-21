-- ============================================================================
-- admin.sql — lula admin 后台登录与 RBAC 数据库结构 (MySQL 5.7+ / 8.0, InnoDB, utf8mb4)
--
-- 覆盖:
--   1. 账号/角色/权限(RBAC) + 用户-角色/角色-权限关联
--   2. 服务端 Session 存储 (HttpOnly Cookie 会话, 仅存 sid 的 sha256)
--   3. 登录一次性 Challenge (nonce + 浏览器绑定 state, 防重放; 暂不做图形验证码)
--   4. 登录审计日志
--   5. 初始化状态元数据 (init.html 首次初始化管理员使用, 依赖唯一键保证多进程安全)
--   6. 操作审计日志 (用户/角色/权限/系统设置变更与危险操作)
--   7. 系统设置键值对 (运行时业务参数白名单: site_name / site_announcement / page_size)
--
-- 约定:
--   - 所有表以 `lula_admin_` 开头; Session/Challenge 主键以 `lula_` 开头
--   - 所有时间字段统一 UTC; 连接后需执行 SET time_zone = '+00:00'
--   - 密码使用 PBKDF2-HMAC-SHA256 派生并保存为: pbkdf2$sha256$iter=120000$<salt_hex>$<hash_hex>
--   - 会话 Cookie 名: lula_admin_sid (HttpOnly; SameSite=Lax; Path=/)
--   - 登录 Challenge 绑定 Cookie 名: lula_admin_login_state
--   - 不写入默认管理员账号, 由 init.html 页面调用初始化接口创建
-- ============================================================================

CREATE DATABASE IF NOT EXISTS `lula_admin`
  DEFAULT CHARACTER SET utf8mb4
  COLLATE utf8mb4_unicode_ci;

USE `lula_admin`;

SET NAMES utf8mb4;
SET time_zone = '+00:00';
SET FOREIGN_KEY_CHECKS = 0;

-- ----------------------------------------------------------------------------
-- 系统元数据 (初始化标记等)
--   initialized_at 唯一键: 初始化时在同一事务内 INSERT 该 key 作为跨进程互斥,
--   插入成功(影响行数=1)才继续创建 super_admin 账号; 唯一键冲突即已初始化/进行中.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `lula_admin_meta` (
  `lula_key` VARCHAR(64) NOT NULL,
  `lula_value` VARCHAR(255) NOT NULL DEFAULT '',
  `updated_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  PRIMARY KEY (`lula_key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='后台系统元数据';

-- ----------------------------------------------------------------------------
-- 后台账号
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `lula_admin_user` (
  `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `username` VARCHAR(64) NOT NULL COMMENT '登录账号 (唯一)',
  `password_hash` VARCHAR(255) NOT NULL COMMENT 'KDF 哈希: pbkdf2$sha256$iter=120000$<salt_hex>$<hash_hex>',
  `nickname` VARCHAR(64) NOT NULL DEFAULT '' COMMENT '显示名称',
  `avatar` VARCHAR(255) NOT NULL DEFAULT '' COMMENT '头像地址',
  `email` VARCHAR(128) NOT NULL DEFAULT '',
  `status` TINYINT NOT NULL DEFAULT 1 COMMENT '1=启用 0=禁用',
  `last_login_at` DATETIME(3) NULL DEFAULT NULL COMMENT 'UTC',
  `last_login_ip` VARCHAR(64) NOT NULL DEFAULT '',
  `password_changed_at` DATETIME(3) NULL DEFAULT NULL COMMENT 'UTC',
  `created_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  `updated_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_lula_admin_user_username` (`username`),
  KEY `idx_lula_admin_user_status` (`status`),
  KEY `idx_lula_admin_user_email` (`email`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='后台账号';

-- ----------------------------------------------------------------------------
-- 角色
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `lula_admin_role` (
  `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `code` VARCHAR(64) NOT NULL COMMENT '角色编码, 如 super_admin / operator',
  `name` VARCHAR(64) NOT NULL COMMENT '角色名称',
  `is_super` TINYINT NOT NULL DEFAULT 0 COMMENT '1=超级管理员 (拥有全部权限)',
  `status` TINYINT NOT NULL DEFAULT 1 COMMENT '1=启用 0=禁用',
  `sort` INT NOT NULL DEFAULT 0,
  `remark` VARCHAR(255) NOT NULL DEFAULT '',
  `created_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  `updated_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_lula_admin_role_code` (`code`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='后台角色';

-- ----------------------------------------------------------------------------
-- 权限 / 菜单 (树形)
--   perm_type: 1=目录 2=菜单页面 3=按钮/接口
--   菜单渲染: perm_type IN (1,2) AND status=1 AND visible=1, 按 parent_id + sort 组树
--   接口鉴权: 按 code 校验 (如 system:user:list), api_path/http_method 记录契约
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `lula_admin_permission` (
  `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `parent_id` BIGINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '父级权限 id, 0=根',
  `code` VARCHAR(128) NOT NULL COMMENT '权限码, 如 menu:workspace:dashboard / system:user:list',
  `name` VARCHAR(64) NOT NULL COMMENT '显示名称',
  `perm_type` TINYINT NOT NULL DEFAULT 2 COMMENT '1=目录 2=菜单页面 3=按钮/接口',
  `icon` VARCHAR(64) NOT NULL DEFAULT '' COMMENT 'layui 图标 class',
  `href` VARCHAR(255) NOT NULL DEFAULT '' COMMENT '菜单对应视图路径',
  `open_type` VARCHAR(32) NOT NULL DEFAULT '_component' COMMENT '菜单打开方式: _component/_iframe/_layer/_blank',
  `http_method` VARCHAR(16) NOT NULL DEFAULT '' COMMENT '接口权限对应的 HTTP 方法',
  `api_path` VARCHAR(255) NOT NULL DEFAULT '' COMMENT '接口权限对应的 API 路径 (可含 REST 参数)',
  `sort` INT NOT NULL DEFAULT 0,
  `visible` TINYINT NOT NULL DEFAULT 1 COMMENT '1=侧栏可见 0=仅作权限/路由',
  `status` TINYINT NOT NULL DEFAULT 1 COMMENT '1=启用 0=禁用',
  `created_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  `updated_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_lula_admin_permission_code` (`code`),
  KEY `idx_lula_admin_permission_parent` (`parent_id`, `sort`),
  KEY `idx_lula_admin_permission_api` (`api_path`, `http_method`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='后台权限/菜单';

-- ----------------------------------------------------------------------------
-- 用户-角色关联
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `lula_admin_user_role` (
  `user_id` BIGINT UNSIGNED NOT NULL,
  `role_id` BIGINT UNSIGNED NOT NULL,
  `created_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  PRIMARY KEY (`user_id`, `role_id`),
  KEY `idx_lula_admin_user_role_role` (`role_id`),
  CONSTRAINT `fk_lula_admin_user_role_user` FOREIGN KEY (`user_id`)
    REFERENCES `lula_admin_user` (`id`) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `fk_lula_admin_user_role_role` FOREIGN KEY (`role_id`)
    REFERENCES `lula_admin_role` (`id`) ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='用户-角色关联';

-- ----------------------------------------------------------------------------
-- 角色-权限关联
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `lula_admin_role_permission` (
  `role_id` BIGINT UNSIGNED NOT NULL,
  `permission_id` BIGINT UNSIGNED NOT NULL,
  `created_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  PRIMARY KEY (`role_id`, `permission_id`),
  KEY `idx_lula_admin_role_permission_perm` (`permission_id`),
  CONSTRAINT `fk_lula_admin_role_permission_role` FOREIGN KEY (`role_id`)
    REFERENCES `lula_admin_role` (`id`) ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `fk_lula_admin_role_permission_perm` FOREIGN KEY (`permission_id`)
    REFERENCES `lula_admin_permission` (`id`) ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='角色-权限关联';

-- ----------------------------------------------------------------------------
-- 登录会话 (只存 sid 的 sha256, Cookie 中为原始 lula_admin_sid)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `lula_admin_session` (
  `lula_sid_hash` CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT 'sha256(session id) hex',
  `user_id` BIGINT UNSIGNED NOT NULL,
  `ip` VARCHAR(64) NOT NULL DEFAULT '',
  `user_agent` VARCHAR(255) NOT NULL DEFAULT '',
  `created_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  `last_seen_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  `expires_at` DATETIME(3) NOT NULL COMMENT 'UTC',
  `revoked_at` DATETIME(3) NULL DEFAULT NULL COMMENT 'UTC; 注销/强制下线时间',
  PRIMARY KEY (`lula_sid_hash`),
  KEY `idx_lula_admin_session_user` (`user_id`),
  KEY `idx_lula_admin_session_expires` (`expires_at`),
  CONSTRAINT `fk_lula_admin_session_user` FOREIGN KEY (`user_id`)
    REFERENCES `lula_admin_user` (`id`) ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='后台登录会话';

-- ----------------------------------------------------------------------------
-- 登录一次性 Challenge (防重放 / 登录 CSRF 绑定; 暂不做图形验证码)
--   GET /api/admin/login-init 生成一行, 返回 nonce,
--   并下发 lula_admin_login_state Cookie (HttpOnly, 短 TTL);
--   POST /api/admin/login 必须携带同一 Cookie 与 lula_nonce,
--   服务端原子 UPDATE used_at 占位后再校验密码.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `lula_admin_login_challenge` (
  `lula_nonce` CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT '一次性随机 nonce hex',
  `lula_state_hash` CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT 'sha256(浏览器绑定 state) hex',
  `expires_at` DATETIME(3) NOT NULL COMMENT 'UTC',
  `used_at` DATETIME(3) NULL DEFAULT NULL COMMENT 'UTC',
  `created_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  PRIMARY KEY (`lula_nonce`),
  KEY `idx_lula_admin_login_challenge_expires` (`expires_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='登录一次性 Challenge';

-- ----------------------------------------------------------------------------
-- 登录审计日志
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `lula_admin_login_log` (
  `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` BIGINT UNSIGNED NULL DEFAULT NULL COMMENT '成功登录时关联账号',
  `username` VARCHAR(64) NOT NULL DEFAULT '' COMMENT '提交的账号 (不存密码)',
  `ip` VARCHAR(64) NOT NULL DEFAULT '',
  `user_agent` VARCHAR(255) NOT NULL DEFAULT '',
  `result` TINYINT NOT NULL DEFAULT 0 COMMENT '1=成功 0=失败',
  `reason` VARCHAR(64) NOT NULL DEFAULT '' COMMENT '失败原因码: bad_credentials/disabled/challenge_invalid/init_required 等',
  `created_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  PRIMARY KEY (`id`),
  KEY `idx_lula_admin_login_log_user_time` (`user_id`, `created_at`),
  KEY `idx_lula_admin_login_log_username_time` (`username`, `created_at`),
  KEY `idx_lula_admin_login_log_ip_time` (`ip`, `created_at`),
  CONSTRAINT `fk_lula_admin_login_log_user` FOREIGN KEY (`user_id`)
    REFERENCES `lula_admin_user` (`id`) ON DELETE SET NULL ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='登录审计日志';

-- ----------------------------------------------------------------------------
-- 操作审计日志 (设置变更、用户/角色/权限变更、危险操作)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `lula_admin_operation_log` (
  `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` BIGINT UNSIGNED NULL DEFAULT NULL COMMENT '操作人 (删除账号后置空)',
  `username` VARCHAR(64) NOT NULL DEFAULT '' COMMENT '操作人账号快照',
  `action` VARCHAR(64) NOT NULL DEFAULT '' COMMENT '操作标识, 如 user:create / setting:danger:clear-logs',
  `target` VARCHAR(128) NOT NULL DEFAULT '' COMMENT '操作对象, 如 user:12 / role:3',
  `detail` VARCHAR(1024) NOT NULL DEFAULT '' COMMENT '操作详情摘要',
  `ip` VARCHAR(64) NOT NULL DEFAULT '',
  `user_agent` VARCHAR(255) NOT NULL DEFAULT '',
  `result` TINYINT NOT NULL DEFAULT 1 COMMENT '1=成功 0=失败',
  `created_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  PRIMARY KEY (`id`),
  KEY `idx_lula_admin_operation_log_user_time` (`user_id`, `created_at`),
  KEY `idx_lula_admin_operation_log_action_time` (`action`, `created_at`),
  CONSTRAINT `fk_lula_admin_operation_log_user` FOREIGN KEY (`user_id`)
    REFERENCES `lula_admin_user` (`id`) ON DELETE SET NULL ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='操作审计日志';

-- ----------------------------------------------------------------------------
-- 系统设置 (运行时业务参数键值对, 白名单键由后端维护)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `lula_admin_setting` (
  `lula_key` VARCHAR(64) NOT NULL,
  `lula_value` VARCHAR(1024) NOT NULL DEFAULT '',
  `value_type` VARCHAR(16) NOT NULL DEFAULT 'string' COMMENT 'string/int/bool',
  `group_key` VARCHAR(32) NOT NULL DEFAULT 'basic' COMMENT '分组',
  `remark` VARCHAR(255) NOT NULL DEFAULT '',
  `updated_by` BIGINT UNSIGNED NULL DEFAULT NULL,
  `updated_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  PRIMARY KEY (`lula_key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='系统设置键值对';

SET FOREIGN_KEY_CHECKS = 1;

-- ----------------------------------------------------------------------------
-- 种子数据: 角色
-- ----------------------------------------------------------------------------
INSERT INTO `lula_admin_role` (`id`, `code`, `name`, `is_super`, `status`, `sort`, `remark`) VALUES
  (1, 'super_admin', '超级管理员', 1, 1, 0, '拥有全部权限, 不受权限码限制'),
  (2, 'operator', '操作员', 0, 1, 10, '示例角色: 通用首页 + 个人资料访问权限, 无管理统计与系统管理权限')
ON DUPLICATE KEY UPDATE `name` = VALUES(`name`), `remark` = VALUES(`remark`), `is_super` = VALUES(`is_super`);

-- ----------------------------------------------------------------------------
-- 种子数据: 菜单/权限
-- ----------------------------------------------------------------------------
INSERT INTO `lula_admin_permission`
  (`id`, `parent_id`, `code`, `name`, `perm_type`, `icon`, `href`, `open_type`, `http_method`, `api_path`, `sort`, `visible`, `status`) VALUES
  -- 首页 (内置强制权限: 所有角色自动拥有且不可取消; 菜单节点由 MenuService 固定返回, 管理员/普通用户指向不同页面)
  (3, 0, 'menu:home', '首页', 2, 'layui-icon layui-icon-home', 'view/dashboard/home.html', '_component', '', '', 0, 0, 1),
  -- 工作空间 (侧栏菜单隐藏, 仅作 dashboard:view 接口权限分组)
  (1, 0, 'menu:workspace', '工作空间', 1, 'layui-icon layui-icon-console', '', '', '', '', 10, 1, 1),
  (12, 1, 'menu:workspace:dashboard', '仪表盘', 2, 'layui-icon layui-icon-home', 'view/dashboard/index.html', '_component', '', '', 9, 0, 1),
  (1201, 12, 'dashboard:view', '查看仪表盘统计', 3, '', '', '', 'GET', '/api/admin/dashboard/stats', 1, 0, 1),
  -- 系统管理
  (8, 0, 'menu:system', '系统管理', 1, 'layui-icon layui-icon-set', '', '', '', '', 90, 1, 1),
  (80, 8, 'menu:system:user', '用户管理', 2, 'layui-icon layui-icon-username', 'view/system/user.html', '_component', '', '', 91, 1, 1),
  (81, 8, 'menu:system:role', '角色管理', 2, 'layui-icon layui-icon-auz', 'view/system/role.html', '_component', '', '', 92, 1, 1),
  (82, 8, 'menu:system:permission', '权限管理', 2, 'layui-icon layui-icon-tree', 'view/system/permission.html', '_component', '', '', 93, 1, 1),
  (83, 8, 'menu:system:log', '日志管理', 2, 'layui-icon layui-icon-log', 'view/system/log.html', '_component', '', '', 94, 1, 1),
  (84, 8, 'menu:system:setting', '系统设置', 2, 'layui-icon layui-icon-set', 'view/system/setting.html', '_component', '', '', 95, 1, 1),
  -- 个人资料 (不在侧栏显示, 由顶部用户菜单打开)
  (5555, 0, 'menu:profile', '个人资料', 2, 'layui-icon layui-icon-username', 'view/profile/index.html', '_component', '', '', 999, 0, 1),
  -- 按钮/接口权限: 用户管理 (写操作统一 POST)
  (8001, 80, 'system:user:list', '用户列表', 3, '', '', '', 'GET', '/api/admin/users', 1, 0, 1),
  (8002, 80, 'system:user:create', '新增用户', 3, '', '', '', 'POST', '/api/admin/users/create', 2, 0, 1),
  (8003, 80, 'system:user:update', '编辑用户', 3, '', '', '', 'POST', '/api/admin/users/update', 3, 0, 1),
  (8004, 80, 'system:user:delete', '删除用户', 3, '', '', '', 'POST', '/api/admin/users/delete', 4, 0, 1),
  (8005, 80, 'system:user:status', '启用/禁用用户', 3, '', '', '', 'POST', '/api/admin/users/status', 5, 0, 1),
  (8006, 80, 'system:user:password', '重置用户密码', 3, '', '', '', 'POST', '/api/admin/users/password', 6, 0, 1),
  (8007, 80, 'system:user:roles', '分配用户角色', 3, '', '', '', 'POST', '/api/admin/users/roles', 7, 0, 1),
  -- 角色管理
  (8101, 81, 'system:role:list', '角色列表', 3, '', '', '', 'GET', '/api/admin/roles', 1, 0, 1),
  (8102, 81, 'system:role:create', '新增角色', 3, '', '', '', 'POST', '/api/admin/roles/create', 2, 0, 1),
  (8103, 81, 'system:role:update', '编辑角色', 3, '', '', '', 'POST', '/api/admin/roles/update', 3, 0, 1),
  (8104, 81, 'system:role:delete', '删除角色', 3, '', '', '', 'POST', '/api/admin/roles/delete', 4, 0, 1),
  (8105, 81, 'system:role:permissions', '分配角色权限', 3, '', '', '', 'POST', '/api/admin/roles/permissions', 5, 0, 1),
  -- 权限管理
  (8201, 82, 'system:permission:list', '权限列表', 3, '', '', '', 'GET', '/api/admin/permissions', 1, 0, 1),
  (8202, 82, 'system:permission:create', '新增权限', 3, '', '', '', 'POST', '/api/admin/permissions/create', 2, 0, 1),
  (8203, 82, 'system:permission:update', '编辑权限', 3, '', '', '', 'POST', '/api/admin/permissions/update', 3, 0, 1),
  (8204, 82, 'system:permission:delete', '删除权限', 3, '', '', '', 'POST', '/api/admin/permissions/delete', 4, 0, 1),
  -- 日志管理
  (8301, 83, 'system:log:list', '登录日志列表', 3, '', '', '', 'GET', '/api/admin/login-logs', 1, 0, 1),
  (8302, 83, 'system:log:operation', '操作日志列表', 3, '', '', '', 'GET', '/api/admin/operation-logs', 2, 0, 1),
  -- 系统设置
  (8401, 84, 'system:setting:view', '查看系统设置', 3, '', '', '', 'GET', '/api/admin/settings', 1, 0, 1),
  (8402, 84, 'system:setting:update', '保存系统设置', 3, '', '', '', 'POST', '/api/admin/settings/update', 2, 0, 1),
  (8403, 84, 'system:setting:danger:logout', '强制全部下线', 3, '', '', '', 'POST', '/api/admin/settings/danger/revoke-sessions', 3, 0, 1),
  (8404, 84, 'system:setting:danger:cleanup', '清理过期数据', 3, '', '', '', 'POST', '/api/admin/settings/danger/cleanup', 4, 0, 1),
  (8405, 84, 'system:setting:danger:log', '清理登录日志', 3, '', '', '', 'POST', '/api/admin/settings/danger/clear-logs', 5, 0, 1),
  -- 个人资料
  (555501, 5555, 'profile:view', '查看个人资料', 3, '', '', '', 'GET', '/api/admin/me', 1, 0, 1),
  (555502, 5555, 'profile:update', '修改个人资料', 3, '', '', '', 'POST', '/api/admin/me/update', 2, 0, 1),
  (555503, 5555, 'profile:password', '修改个人密码', 3, '', '', '', 'POST', '/api/admin/me/password', 3, 0, 1)
ON DUPLICATE KEY UPDATE
  `parent_id` = VALUES(`parent_id`), `name` = VALUES(`name`), `perm_type` = VALUES(`perm_type`),
  `icon` = VALUES(`icon`), `href` = VALUES(`href`), `open_type` = VALUES(`open_type`),
  `http_method` = VALUES(`http_method`), `api_path` = VALUES(`api_path`), `sort` = VALUES(`sort`),
  `visible` = VALUES(`visible`), `status` = VALUES(`status`);

-- 清理历史演示菜单/权限 (分析页/工作台/列表页面/扩展组件等演示页已下线; 删除权限时
-- 角色-权限关联由外键 ON DELETE CASCADE 同步清理, 重复执行 SQL 也不会残留)
DELETE FROM `lula_admin_permission` WHERE `code` IN (
  'menu:workspace:analysis', 'menu:workspace:console',
  'menu:listing', 'menu:listing:table',
  'menu:component', 'menu:component:admin', 'menu:component:grid',
  'menu:component:toast', 'menu:component:nprogress'
);

-- 内置首页权限: 所有角色自动拥有且不可取消 (新建角色由 RoleService 自动绑定)
INSERT INTO `lula_admin_role_permission` (`role_id`, `permission_id`)
  SELECT r.`id`, p.`id`
    FROM `lula_admin_role` r
    JOIN `lula_admin_permission` p ON p.`code` = 'menu:home'
ON DUPLICATE KEY UPDATE `role_id` = `lula_admin_role_permission`.`role_id`;

-- 超级管理员: 绑定全部权限 (is_super=1 时业务层直接放行, 绑定用于后台展示与审计)
INSERT INTO `lula_admin_role_permission` (`role_id`, `permission_id`)
  SELECT 1, `id` FROM `lula_admin_permission`
ON DUPLICATE KEY UPDATE `role_id` = `lula_admin_role_permission`.`role_id`;

-- 示例操作员: 通用首页 + 个人资料访问权限 (无管理统计/系统管理权限)
-- 清理历史演示绑定与空目录/仪表盘绑定 (演示权限行已在上方删除并级联清理),
-- 保证脚本重跑后权限种子一致
DELETE FROM `lula_admin_role_permission`
 WHERE `role_id` = 2 AND `permission_id` IN (1, 12);
INSERT INTO `lula_admin_role_permission` (`role_id`, `permission_id`) VALUES
  (2, 3), (2, 5555), (2, 555501), (2, 555502), (2, 555503)
ON DUPLICATE KEY UPDATE `role_id` = `lula_admin_role_permission`.`role_id`;

-- ----------------------------------------------------------------------------
-- 种子数据: 系统设置 (仅补充缺失键, 不覆盖已修改的值)
-- ----------------------------------------------------------------------------
INSERT INTO `lula_admin_setting` (`lula_key`, `lula_value`, `value_type`, `group_key`, `remark`) VALUES
  ('site_name', 'Lula Admin', 'string', 'basic', '站点名称'),
  ('site_announcement', '', 'string', 'basic', '站点公告'),
  ('page_size', '10', 'int', 'basic', '默认分页大小 (5-100)')
ON DUPLICATE KEY UPDATE
  `value_type` = VALUES(`value_type`), `group_key` = VALUES(`group_key`), `remark` = VALUES(`remark`);

-- ----------------------------------------------------------------------------
-- 初始化管理员账号 (多进程安全的原子逻辑):
--   0) 入口访问控制 (服务端强制): init.html 不直接由静态目录暴露, GET /init.html 走 httpd 路由:
--      已初始化 (lula_admin_meta 存在 initialized_at) => 302 跳转 /login.html, 不允许打开 init 页面;
--      未初始化 => 才返回 init.html 页面内容. init.html 前端加载时调 GET /api/admin/init 仅作兜底,
--      已初始化则 location.replace('/login.html').
--   1) 所有进程必须读取同一环境变量 LULA_ADMIN_INIT_TOKEN (未配置时 init 接口返回 503 不可用,
--      不在进程内随机生成 token, 避免多进程 token 不一致).
--   2) init.html 调 GET /api/admin/init 仅用于展示判断 (查 lula_admin_meta.initialized_at);
--      POST /api/admin/init 的准入不依赖前置查询, 服务端在单个 DB 事务内执行:
--        BEGIN;
--        INSERT INTO lula_admin_meta (lula_key, lula_value)
--          VALUES ('initialized_at', UTC_TIMESTAMP(3));   -- 唯一键冲突 => 已初始化/并发初始化, 回滚并返回 409
--        INSERT INTO lula_admin_user (username, password_hash, nickname, status) ...;
--        INSERT INTO lula_admin_user_role (user_id, role_id) VALUES (LAST_INSERT_ID(), 1);
--        COMMIT;
--      任何步骤失败必须 ROLLBACK; 由主键唯一性保证多进程只会有一个成功.
--   3) 初始化时创建的用户绑定 super_admin 角色 (种子 id=1).
--   4) password_hash 格式:
--      pbkdf2$sha256$iter=120000$<salt_hex>$<hash_hex>
--      (salt = crypto.randomkey_ex(16, true); hash = crypto.pbkdf2('sha256', password, salt, 120000, true))
-- ----------------------------------------------------------------------------

-- 过期数据清理 (可定时执行或登录时顺带清理):
--   DELETE FROM lula_admin_login_challenge WHERE expires_at < UTC_TIMESTAMP(3) - INTERVAL 1 DAY;
--   DELETE FROM lula_admin_session WHERE expires_at < UTC_TIMESTAMP(3) - INTERVAL 1 DAY;
