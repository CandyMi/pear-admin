-- ============================================================================
-- admin.sql — lula admin 后台登录与 RBAC 数据库结构 (MySQL 5.7+ / 8.0, InnoDB, utf8mb4)
--
-- 覆盖:
--   1. 账号/角色/权限(RBAC) + 用户-角色/角色-权限关联
--   2. 服务端 Session 存储 (HttpOnly Cookie 会话, 仅存 sid 的 sha256)
--   3. 登录一次性 Challenge (nonce + 浏览器绑定 state + 图形验证码摘要, 防重放/登录 CSRF/自动化爆破)
--   4. 登录审计日志
--   5. 初始化状态元数据 (init.html 首次初始化管理员使用, 依赖唯一键保证多进程安全)
--   6. 操作审计日志 (用户/角色/权限/系统设置变更与危险操作)
--   7. 系统设置键值对 (运行时业务参数白名单: site_name / site_announcement / page_size)
--
-- 约定:
--   - 所有表以 `lula_admin_` 开头; Session/Challenge 主键以 `lula_` 开头
--   - 所有时间字段统一 UTC; 连接后需执行 SET time_zone = '+00:00'
--   - 密码使用 PBKDF2-HMAC-SHA256 派生并保存为: pbkdf2$sha256$iter=120000$<salt_hex>$<hash_hex>
--   - 本文件仅创建数据库与基础表结构 (不写入角色/权限/系统设置等种子数据);
--     内置种子数据在 sql/seed.sql, 由 init.html 完成管理员初始化时在事务内执行
--   - 增量变更: 已上线库的表结构/权限/菜单/授权变更放在 sql/migrations/<版本>_<描述>.sql,
--     由 ./cli migrate 执行并记录到 lula_admin_migration (见 sql/migrations/README.md)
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
--   插入成功(影响行数=1)才继续创建系统管理员账号; 唯一键冲突即已初始化/进行中.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `lula_admin_meta` (
  `lula_key` VARCHAR(64) NOT NULL,
  `lula_value` VARCHAR(255) NOT NULL DEFAULT '',
  `updated_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  PRIMARY KEY (`lula_key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='后台系统元数据';

-- ----------------------------------------------------------------------------
-- 数据库迁移记录 (./cli migrate 维护; 与 lula/lualib/admin/cli/migrate.lua 中 DDL 保持一致)
--   version = 迁移脚本文件名去掉 .sql, 按字典序升序执行;
--   checksum = 脚本内容 sha256 hex, 用于检测已执行脚本是否被修改 (drift).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `lula_admin_migration` (
  `version` VARCHAR(128) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT '迁移版本 (脚本文件名, 不含 .sql)',
  `name` VARCHAR(255) NOT NULL DEFAULT '' COMMENT '迁移说明 (脚本文件名)',
  `checksum` CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT '脚本内容 sha256 hex',
  `applied_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT 'UTC',
  `applied_by` VARCHAR(128) NOT NULL DEFAULT '' COMMENT '执行者 (账号@主机)',
  PRIMARY KEY (`version`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='数据库迁移记录';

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
  `code` VARCHAR(64) NOT NULL COMMENT '角色稳定标识 (程序引用键, 创建后不可修改), 如 admin / operator',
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
-- 登录一次性 Challenge (防重放 / 登录 CSRF 绑定 / 图形验证码)
--   GET /api/admin/login-init 生成一行, 返回 nonce 与图形验证码图片,
--   并下发 lula_admin_login_state Cookie (HttpOnly, 短 TTL);
--   POST /api/admin/login 必须携带同一 Cookie、lula_nonce 与验证码,
--   服务端原子 UPDATE used_at 占位后再校验验证码摘要与密码.
--   图形验证码启用时 lula_state_hash = sha256(state .. ':' .. 验证码) (复用本列,
--   不新增字段/迁移); 未启用时为 sha256(state).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `lula_admin_login_challenge` (
  `lula_nonce` CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT '一次性随机 nonce hex',
  `lula_state_hash` CHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL COMMENT 'state 摘要 hex (启用图形验证码时为 sha256(state:验证码))',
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
  `reason` VARCHAR(64) NOT NULL DEFAULT '' COMMENT '失败原因码: bad_credentials/disabled/challenge_invalid/captcha_invalid/init_required 等',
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
-- 种子数据 (不在此文件):
--   内置角色 / 菜单权限 / 角色授权 / 系统设置定义在 sql/seed.sql,
--   由 init.html 完成管理员初始化时在事务内执行 (见 lualib/admin/auth/bootstrap.lua + auth/seed.lua);
--   本文件只负责创建数据库与基础表结构。
-- ----------------------------------------------------------------------------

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
--        执行 sql/seed.sql (内置角色 / 菜单权限 / 角色授权 / 系统设置; 同一事务内, 失败回滚)
--        INSERT INTO lula_admin_user (username, password_hash, nickname, status) ...;
--        INSERT INTO lula_admin_user_role (user_id, role_id)
--          SELECT LAST_INSERT_ID(), id FROM lula_admin_role WHERE code = 'admin';
--        COMMIT;
--      任何步骤失败必须 ROLLBACK; 由主键唯一性保证多进程只会有一个成功.
--   3) 初始化时创建的用户绑定系统管理员角色 (code=admin, 由 sql/seed.sql 在绑定前写入).
--   4) password_hash 格式:
--      pbkdf2$sha256$iter=120000$<salt_hex>$<hash_hex>
--      (salt = crypto.randomkey_ex(16, true); hash = crypto.pbkdf2('sha256', password, salt, 120000, true))
-- ----------------------------------------------------------------------------

-- 过期数据清理 (可定时执行或登录时顺带清理):
--   DELETE FROM lula_admin_login_challenge WHERE expires_at < UTC_TIMESTAMP(3);
--   DELETE FROM lula_admin_session WHERE expires_at < UTC_TIMESTAMP(3) OR revoked_at IS NOT NULL;

-- ----------------------------------------------------------------------------
-- 数据库增量迁移 (已上线库的新增表/字段/权限/菜单/授权变更):
--   - 本文件 (admin.sql) 仅创建库与基础表结构 (各语句 IF NOT EXISTS 幂等), 不写入业务种子数据;
--     已上线库升级不依赖重跑本文件;
--   - 每次新功能把变更写成 <repo>/lula/sql/migrations/<版本>_<描述>.sql, 随代码提交,
--     同步到 runtime 的 sql/migrations/ 后执行:
--       cd <runtime> && ./cli migrate
--   - migrate 会把已执行脚本记录到 lula_admin_migration (version 主键 + checksum),
--     已记录的脚本跳过、已执行脚本被改动会报 drift 并停止; --status 查看状态, --dry-run 预演;
--   - 新环境: 先执行 `sql` 建表 -> 启动服务并访问 /init.html 初始化管理员 (同时写入 sql/seed.sql 种子数据)
--     -> 按需执行 `migrate` 应用增量脚本;
--   - 详细规范与菜单/权限 Upsert 模板见 sql/migrations/README.md.
-- ----------------------------------------------------------------------------
