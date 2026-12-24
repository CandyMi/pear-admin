# 数据库增量迁移 (sql/migrations)

面向已上线/已有数据的数据库做**增量升级**：新增业务表、字段、索引，或补充菜单/权限/角色授权。
内置基础种子数据（角色 / 菜单权限 / 角色授权 / 系统设置）不在迁移脚本里，而在 `sql/seed.sql`：
`sql/admin.sql` 只负责建库与基础表结构，`sql/seed.sql` 由 `init.html` 完成管理员初始化时由后端在同一事务内执行。
两者配合流程：

```
新环境: ./cli sql (admin.sql 仅建表) -> 启动服务并访问 /init.html 初始化管理员 (写入 sql/seed.sql 种子数据) -> 按需 ./cli migrate
已有环境: 同步代码 (含 sql/seed.sql 与 sql/migrations) -> ./cli migrate (只执行未应用过的脚本)
```

## 文件约定

- 位置：`<repo>/lula/sql/migrations/`；`./cli sync` / `init` / `link` 会同步到 `<runtime>/sql/migrations/`。
- 命名：`<版本>_<描述>.sql`，文件名字典序即执行顺序；建议用日期/序号前缀，只使用 ASCII 字母、数字、下划线、连字符，
  例如 `20261221_01_add_report_menu.sql`、`0002_add_user_phone.sql`。
- 忽略：`README.md`、`.` 开头的隐藏文件、非 `.sql` 文件。
- **只增不改**：已经执行过的迁移脚本不要修改（`lula_admin_migration.checksum` 会检测到并拒绝继续执行）；
  需要修正时新增一个迁移脚本，或用 `migrate --status` 确认目标库当前状态。
- 每个迁移脚本是独立的 SQL 文件（无需 `CREATE DATABASE` / `USE`；`migrate` 会拒绝此类语句并统一使用 `config/admin.json` 的 `db.database`）。

## 执行

```bash
cd <runtime>
./cli migrate --status     # 查看已执行/待执行/脚本变更/缺失脚本
./cli migrate --dry-run    # 列出本次将执行的脚本，不执行
./cli migrate              # 执行全部待执行脚本并写入 lula_admin_migration
```

- 选项：`[--runtime DIR] [--dir DIR] [--status] [--dry-run]`；默认目录为 `<runtime>/sql/migrations`，`--dir` 可指定其他目录。
- 首次执行 `migrate` 会在目标库自动创建 `lula_admin_migration` 表（`version` 主键、`checksum` 脚本 sha256、`applied_at`、`applied_by`），无需先改库。
- 执行顺序：脚本按版本升序逐个执行，脚本内按分号拆分为多条语句顺序执行；任一语句失败即停止，**该脚本不会写入迁移记录**。
- 发布窗口由单人执行一次，避免多实例并发执行同一批迁移。
- 迁移记录表结构（与 `admin.sql` / `migrate.lua` 保持一致，一般无需手工建）：

```sql
CREATE TABLE IF NOT EXISTS `lula_admin_migration` (
  `version` VARCHAR(128) NOT NULL,
  `name` VARCHAR(255) NOT NULL DEFAULT '',
  `checksum` CHAR(64) NOT NULL,
  `applied_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  `applied_by` VARCHAR(128) NOT NULL DEFAULT '',
  PRIMARY KEY (`version`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci COMMENT='数据库迁移记录';
```

## 写什么

### 1. 业务表结构 / 数据

- MySQL 的 DDL 会隐式提交事务，`migrate` 无法整体回滚失败脚本；**脚本应尽量自身幂等**（`CREATE TABLE IF NOT EXISTS`、
  `INSERT ... ON DUPLICATE KEY UPDATE` 等），或确保失败后人工处理可安全重跑。
- 大表变更（加列/加索引）安排在低峰并提前备份，按需使用 `ALGORITHM=INPLACE, LOCK=NONE`；
  接口与表结构的变化按“先加新列/新表 → 代码兼容 → 后清理旧列”向前兼容，便于回滚。
- 不要写 `CREATE DATABASE` / `USE`。

### 2. 菜单与权限（`lula_admin_permission`）

字段含义：

- `perm_type`：`1=目录`、`2=菜单页面`、`3=按钮/接口`
- 菜单显示：`perm_type IN (1,2) AND status=1 AND visible=1`；空目录（无可见子节点）会自动从菜单树剔除
- 接口鉴权：后端 `require_perm` 按 **权限码 `code`** 校验（超管 `is_super=1` 直接放行）；`api_path`/`http_method` 是契约展示字段
- `menu:home` 为内置必选权限，不可删除/改名；`menu` 前缀用于目录/菜单，`<模块>:<资源>:<动作>` 用于接口/按钮

**不要写死自增 id**（线上可能已通过后台权限管理新增记录占用 id），统一按 `code` 唯一键 Upsert，
父子关系用 `SELECT id ... WHERE code = ...` 子查询取得：

```sql
-- 目录节点
INSERT INTO `lula_admin_permission`
  (`parent_id`, `code`, `name`, `perm_type`, `icon`, `href`, `open_type`, `http_method`, `api_path`, `sort`, `visible`, `status`)
VALUES
  (0, 'menu:report', '报表中心', 1, 'layui-icon layui-icon-chart', '', '', '', '', 20, 1, 1)
ON DUPLICATE KEY UPDATE
  `parent_id` = VALUES(`parent_id`), `name` = VALUES(`name`), `perm_type` = VALUES(`perm_type`),
  `icon` = VALUES(`icon`), `href` = VALUES(`href`), `open_type` = VALUES(`open_type`),
  `http_method` = VALUES(`http_method`), `api_path` = VALUES(`api_path`), `sort` = VALUES(`sort`),
  `visible` = VALUES(`visible`), `status` = VALUES(`status`);

-- 菜单页面 (parent_id 按父级 code 获取)
INSERT INTO `lula_admin_permission`
  (`parent_id`, `code`, `name`, `perm_type`, `icon`, `href`, `open_type`, `http_method`, `api_path`, `sort`, `visible`, `status`)
SELECT `id`, 'menu:report:list', '报表列表', 2, '', 'view/report/index.html', '_component', '', '', 21, 1, 1
  FROM `lula_admin_permission` WHERE `code` = 'menu:report'
ON DUPLICATE KEY UPDATE
  `parent_id` = VALUES(`parent_id`), `name` = VALUES(`name`), `perm_type` = VALUES(`perm_type`),
  `icon` = VALUES(`icon`), `href` = VALUES(`href`), `open_type` = VALUES(`open_type`),
  `http_method` = VALUES(`http_method`), `api_path` = VALUES(`api_path`), `sort` = VALUES(`sort`),
  `visible` = VALUES(`visible`), `status` = VALUES(`status`);

-- 接口权限 (挂在菜单页面节点下; code 必须与后端 routes.lua/api.lua 中的 require_perm 完全一致)
INSERT INTO `lula_admin_permission`
  (`parent_id`, `code`, `name`, `perm_type`, `icon`, `href`, `open_type`, `http_method`, `api_path`, `sort`, `visible`, `status`)
SELECT `id`, 'report:list', '查看报表', 3, '', '', '', 'GET', '/api/admin/reports', 1, 0, 1
  FROM `lula_admin_permission` WHERE `code` = 'menu:report:list'
ON DUPLICATE KEY UPDATE
  `parent_id` = VALUES(`parent_id`), `name` = VALUES(`name`), `perm_type` = VALUES(`perm_type`),
  `icon` = VALUES(`icon`), `href` = VALUES(`href`), `open_type` = VALUES(`open_type`),
  `http_method` = VALUES(`http_method`), `api_path` = VALUES(`api_path`), `sort` = VALUES(`sort`),
  `visible` = VALUES(`visible`), `status` = VALUES(`status`);
```

### 3. 角色授权（`lula_admin_role_permission`）

- 超级管理员（`is_super=1`）：接口校验直接放行、菜单按权限行实时加载，**新权限无需绑定即可见可用**（种子仍会为超管补全绑定供后台展示）。
- 普通角色：必须按 `role.code` + `permission.code` 显式授权；同样不要写死 id：
- `role.code` 是角色稳定标识（创建后不可修改，如 `admin` / `operator`），仅用于 SQL 查找关联、迁移定位与审计展示，不参与权限判断（权限判断只看 `is_super` 与 `permission.code`）：

```sql
INSERT INTO `lula_admin_role_permission` (`role_id`, `permission_id`)
SELECT r.`id`, p.`id`
  FROM `lula_admin_role` r
  JOIN `lula_admin_permission` p ON p.`code` IN ('menu:report', 'menu:report:list', 'report:list')
 WHERE r.`code` = 'operator'
ON DUPLICATE KEY UPDATE `role_id` = `lula_admin_role_permission`.`role_id`;
```

也允许管理员在后台「权限管理 / 角色管理」中临时维护权限与授权；这类手工变更不会进入代码仓库，
需要在发布时以迁移脚本为准或在开发环境同步回填，避免多环境漂移。

## 发布流程检查表

1. 全新环境先 `./cli sql` 建表并完成 `/init.html` 管理员初始化（同时执行 `sql/seed.sql` 写入种子数据）；已有环境直接按下述步骤执行增量迁移。
2. 代码与迁移脚本一起提交（新接口的 `require_perm` 权限码与脚本一致；新页面放置 `view/...` 片段并登记菜单 `href`）。
3. 同步源码到 runtime（`./cli sync` 或发布流程中同步 `sql/seed.sql` 与 `sql/migrations/`）。
4. 备份数据库；低峰执行 `cd <runtime> && ./cli migrate`，确认输出 `applied=N`。
5. 重启后台服务；后台验证菜单显示、角色授权、接口访问（超管测过后再用普通角色验证权限码）。
6. `migrate --status` 应无 pending/drift。
