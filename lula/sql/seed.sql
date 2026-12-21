-- seed.sql — lula_admin 内置种子数据 (角色 / 菜单权限 / 角色授权 / 系统设置)
--
-- 执行时机: init.html 完成管理员初始化时, 后端在同一事务内执行本文件
--   (lula/lualib/admin/auth/bootstrap.lua + auth/seed.lua; 路径相对 runtime 根 sql/seed.sql)。
-- 全新环境流程: ./cli sql 只创建库与基础表结构 -> 启动服务 -> /init.html 创建管理员并写入种子数据。
-- 语句保持幂等 (INSERT ... ON DUPLICATE KEY UPDATE); 任一语句失败随初始化事务回滚, 可修正后重试。
-- 已上线库的增量权限/菜单/授权变更写入 sql/migrations/<版本>_<描述>.sql (不要修改本文件已发布内容)。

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

