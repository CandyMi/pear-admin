layui.define(['jquery', 'tools', 'element', 'yaml', 'form', 'tabPage', 'menu', 'page', 'fullscreen', 'messageCenter', 'menuSearch'],
	function (exports) {
		"use strict";

		var $ = layui.jquery,
			form = layui.form,
			yaml = layui.yaml,
			page = layui.page,
			menu = layui.menu,
			tabPage = layui.tabPage,
			messageCenter = layui.messageCenter,
			menuSearch = layui.menuSearch,
			fullscreen = layui.fullscreen,
			tools = layui.tools;

		var configurationCache;

		// 主题/布局设置按登录用户隔离存储 (localStorage 键加用户作用域前缀, 切换账号互不影响)
		var THEME_STORAGE_PREFIX = "lula-admin:theme:";
		var GUEST_THEME_SCOPE = "guest";

		function currentThemeScope() {
			try {
				var auth = layui.auth;
				var user = auth && typeof auth.currentUser === "function" ? auth.currentUser() : null;
				if (user && user.id !== undefined && user.id !== null && user.id !== "") {
					return "u" + user.id;
				}
				if (user && user.username) {
					return "n" + encodeURIComponent(user.username);
				}
			} catch (e) { }
			return GUEST_THEME_SCOPE;
		}

		function themeStorageKey(key) {
			return THEME_STORAGE_PREFIX + currentThemeScope() + ":" + key;
		}

		function themeStorageGet(key) {
			return localStorage.getItem(themeStorageKey(key));
		}

		function themeStorageSet(key, value) {
			localStorage.setItem(themeStorageKey(key), value);
		}

		// 解析 #rgb / #rrggbb 颜色, 失败返回 null
		function parseHexColor(hex) {
			var match = /^#?([0-9a-f]{3}|[0-9a-f]{6})$/i.exec(String(hex || "").trim());
			if (!match) {
				return null;
			}
			var value = match[1];
			if (value.length === 3) {
				value = value[0] + value[0] + value[1] + value[1] + value[2] + value[2];
			}
			return {
				r: parseInt(value.slice(0, 2), 16),
				g: parseInt(value.slice(2, 4), 16),
				b: parseInt(value.slice(4, 6), 16)
			};
		}

		function colorToHex(rgb) {
			return "#" + [rgb.r, rgb.g, rgb.b].map(function (v) {
				v = Math.max(0, Math.min(255, Math.round(v)));
				return (v < 16 ? "0" : "") + v.toString(16);
			}).join("");
		}

		// 相对亮度 (WCAG)
		function colorLuminance(rgb) {
			var channel = function (v) {
				v /= 255;
				return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
			};
			return 0.2126 * channel(rgb.r) + 0.7152 * channel(rgb.g) + 0.0722 * channel(rgb.b);
		}

		function contrastRatio(a, b) {
			var l1 = colorLuminance(a);
			var l2 = colorLuminance(b);
			if (l1 < l2) {
				var t = l1;
				l1 = l2;
				l2 = t;
			}
			return (l1 + 0.05) / (l2 + 0.05);
		}

		function mixColor(a, b, t) {
			return {
				r: a.r + (b.r - a.r) * t,
				g: a.g + (b.g - a.g) * t,
				b: a.b + (b.b - a.b) * t
			};
		}

		// 逐步混入目标色直到与背景对比度达标 (默认 WCAG AA 4.5:1)
		function ensureContrastColor(base, background, target, minRatio) {
			if (contrastRatio(base, background) >= minRatio) {
				return colorToHex(base);
			}
			for (var i = 1; i <= 100; i++) {
				var mixed = mixColor(base, target, i / 100);
				if (contrastRatio(mixed, background) >= minRatio) {
					return colorToHex(mixed);
				}
			}
			return colorToHex(target);
		}

		// 计算主题色对应的衍生文字色: 主色背景上的文字 / 浅色背景上的主色文字 / 深色背景上的主色文字
		function themeTextColors(hex) {
			var rgb = parseHexColor(hex);
			if (!rgb) {
				return null;
			}
			var white = { r: 255, g: 255, b: 255 };
			var dark = { r: 31, g: 31, b: 31 };
			var sideDark = { r: 40, g: 51, b: 62 };
			var useLightText = contrastRatio(rgb, white) >= contrastRatio(rgb, dark);
			return {
				contrast: useLightText ? "#ffffff" : "#1f1f1f",
				text: ensureContrastColor(rgb, white, { r: 0, g: 0, b: 0 }, 4.5),
				light: ensureContrastColor(rgb, sideDark, white, 4.5),
				// 主色背景上的选中/悬停叠加色: 白字时加深背景, 深字时提亮背景, 保证文字对比度不下降
				tint: useLightText ? "rgba(0, 0, 0, .18)" : "rgba(255, 255, 255, .16)",
				hover: useLightText ? "rgba(0, 0, 0, .09)" : "rgba(255, 255, 255, .08)"
			};
		}

		var logout = function () { };

		var body = $('body');

		var pearAdmin = new function () {

			this.configuration = {};

			this.configurationPath = "pear.config.yml";

			this.instances = {};

			/**
			 * @since Pear Admin 4.0
			 * 
			 * 获取 pear.config 实现 [ default ] 
			 */
			this.configurationProvider = () => {
				return new Promise((resolve) => {
					if (this.configurationPath.indexOf("yml") == -1) {
						$.ajax({
							type: 'get',
							url: this.configurationPath,
							dataType: 'json',
							async: false,
							success: (result) => {
								resolve(result);
							}
						});
					} else {
						resolve(yaml.load(this.configurationPath));
					}
				})
			}

			/**
			 * @since Pear Admin 4.0 
			 * 
			 * 配置 pear.config 路径
			 */
			this.setConfigurationPath = (path) => {
				this.configurationPath = path;
			}

			/**
			 * @since Pear Admin 4.0
			 * 
			 * 获取 pear.config 实现 [ implement ] 
			 */
			this.setConfigurationProvider = (provider) => {
				this.configurationProvider = provider;
			}

			/**
			 * @since Pear Admin 4.0
			 * 
			 * 获取 pear.config 配置
			 */
			this.getConfiguration = () => {
				return this.configuration;
			}

			/**
			 * @since Pear Admin 4.0
			 * 
			 * Core Function.
			 * 
			 * @param {*} options 
			 */
			this.render = (options) => {
				if (options !== undefined) {
					pearAdmin.apply(options);
				} else {
					this.configurationProvider().then((result) => {
						pearAdmin.apply(result);
					})
				}
			}

			/**
			 * @since Pear Admin 4.0 
			 * 
			 * 启动构建
			 */
			this.apply = function (configuration) {
				configurationCache = configuration;
				pearAdmin.logoRender(configuration);
				pearAdmin.menuRender(configuration);
				pearAdmin.menuSearchRender(configuration);
				pearAdmin.bodyRender(configuration);
				pearAdmin.messageCenterRender(configuration);
				pearAdmin.themeRender(configuration);
				pearAdmin.keepLoad(configuration);
				window.PearAdmin = pearAdmin;
			}

			/**
			 * @since Pear Admin 4.0
			 * 
			 * 菜单搜索
			 */
			this.menuSearchRender = function (options) {
				// 顶栏搜索按钮被注释(暂未启用)时不初始化
				if ($(".menuSearch").length === 0) {
					return;
				}
				menuSearch.render({
					elem: ".menuSearch",
					dataProvider: () => pearAdmin.instances.menu.cache(),
					select: (node) => {
						if (node.type == "1") {
							pearAdmin.instances.menu.selectItem(node.id);
							if (node.openType === "_layer") {
								layer.open({
									type: 2,
									title: data.title,
									content: data.url,
									area: ['80%', '80%'],
									maxmin: true
								})
							} else {
								if (isMuiltTab(options) === "true" ||
									isMuiltTab(options) === true) {
									pearAdmin.instances.tabPage.changePage({
										id: node.id,
										title: node.title,
										type: node.openType,
										url: node.url,
										close: true
									});
								} else {
									pearAdmin.instances.page.changePage({
										href: node.url,
										type: node.openType
									});
								}
							}
						}
					}
				})
			}

			/**
			 * @since Pear Admin 4.0
			 * 
			 * 消息中心
			 */
			this.messageCenterRender = function (options) {
				// 顶栏消息按钮被注释(暂未启用)时不初始化, 避免无意义的消息数据请求
				if ($(".message").length === 0) {
					return;
				}
				messageCenter.render({
					elem: '.message',
					url: options.header.message,
					height: '250px'
				});
			}

			this.logoRender = function (param) {
				$(".layui-logo .logo").attr("src", param.logo.image);
				$(".layui-logo .title").html(param.logo.title);
			}

			/**
			 * @since Pear Admin 4.0
			 * 
			 * 侧边菜单
			 */
			this.menuRender = function (param) {
				pearAdmin.instances.menu = menu.render({
					elem: 'side',
					async: param.menu.async,
					method: param.menu.method,
					control: isControl(param) === 'true' || isControl(param) === true ? 'control' : false,
					controlWidth: param.menu.controlWidth,
					accordion: param.menu.accordion,
					data: param.menu.data,
					url: param.menu.data,
					parseData: false,
					defaultMenu: 0,
					change: function () {
						compatible();
					},
					done: function () {
						pearAdmin.instances.menu.isCollapse = param.menu.collapse;
						pearAdmin.instances.menu.selectItem(param.menu.select);
						if (param.menu.collapse) {
							if ($(window).width() >= 768) {
								collapse()
							}
						}
					}
				});
			}

			/**
			 * @since Pear Admin 4.0
			 * 
			 * 视图容器
			 */
			this.bodyRender = function (param) {

				body.on("click", ".refresh", function () {
					pearAdmin.refresh();
				})

				if (isMuiltTab(param) === "true" || isMuiltTab(param) === true) {

					pearAdmin.instances.tabPage = tabPage.render({
						elem: 'content',
						session: param.tab.session,
						index: 0,
						tabMax: param.tab.max,
						preload: param.tab.preload,
						closeEvent: function (id) {
							pearAdmin.instances.menu.selectItem(id);
						},
						data: [{
							id: param.tab.index.id,
							url: param.tab.index.href,
							title: param.tab.index.title,
							close: false
						}],
						success: function (id) {
							if (param.tab.session) {
								setTimeout(function () {
									pearAdmin.instances.menu.selectItem(id);
									pearAdmin.instances.tabPage.positionTab();
								}, 500)
							}
						}
					});

					pearAdmin.instances.tabPage.click(function (id) {
						if (!param.tab.keepState) {
							pearAdmin.instances.tabPage.refresh(false);
						}
						pearAdmin.instances.tabPage.positionTab();
						pearAdmin.instances.menu.selectItem(id);
					})

					pearAdmin.instances.menu.click(function (dom, data) {
						if (data.menuOpenType === "_layer") {
							layer.open({ type: 2, title: data.menuTitle, content: data.menuUrl, area: ['80%', '80%'], maxmin: true })
						} else {
							pearAdmin.instances.tabPage.changePage({
								id: data.menuId,
								title: data.menuTitle,
								type: data.menuOpenType,
								url: data.menuUrl,
								close: true
							});
						}
						compatible();
					})

				} else {

					pearAdmin.instances.page = page.render({
						elem: 'content',
						title: '首页',
						url: param.tab.index.href
					});

					pearAdmin.instances.menu.click(function (dom, data) {
						if (data.menuOpenType === "_layer") {
							layer.open({ type: 2, title: data.menuTitle, content: data.menuUrl, area: ['80%', '80%'], maxmin: true })
						} else {
							pearAdmin.instances.page.changePage({ href: data.menuUrl, type: data.menuOpenType });
						}
						compatible()
					})
				}
			}

			this.keepLoad = function (param) {
				compatible()
				// 默认渲染完成即隐藏加载层; other.keepLoad > 0 时按配置保留最短展示时长
				var delay = parseInt(param && param.other && param.other.keepLoad, 10);
				if (delay > 0) {
					setTimeout(function () {
						$(".loader-wrapper").fadeOut(200);
					}, delay);
				} else {
					$(".loader-wrapper").fadeOut(200);
				}
			}

			/***
			 * @since Pear Admin 4.0
			 *
			 * 切换主题色
			 */
			this.changeTheme = function () {
				const variableKey = "--global-primary-color";
				const variableVal = themeStorageGet("theme-color-color") || "#16baaa";
				document.documentElement.style.setProperty(variableKey, variableVal);
				var textColors = themeTextColors(variableVal);
				if (textColors) {
					document.documentElement.style.setProperty("--global-primary-contrast", textColors.contrast);
					document.documentElement.style.setProperty("--global-primary-text", textColors.text);
					document.documentElement.style.setProperty("--global-primary-light", textColors.light);
					document.documentElement.style.setProperty("--global-primary-tint", textColors.tint);
					document.documentElement.style.setProperty("--global-primary-hover", textColors.hover);
				}
			}

			/**
			 * @since Pear Admin 4.0
			 * 
			 * 主题配置
			 */
			this.themeRender = function (option) {
				if (option.theme.allowCustom === false) {
					$(".theme-setting").closest("dd").remove();
				}
				var colorId = themeStorageGet("theme-color");
				var currentColor = getColorById(colorId);
				themeStorageSet("theme-color", currentColor.id);
				themeStorageSet("theme-color-color", currentColor.color);
				themeStorageSet("theme-color-second", currentColor.second);
				pearAdmin.changeTheme();

				var menu = themeStorageGet("theme-menu");
				if (menu === null) {
					menu = option.theme.defaultMenu;
				} else {
					if (option.theme.allowCustom === false) {
						menu = option.theme.defaultMenu;
					}
				}

				var header = themeStorageGet("theme-header");
				if (header === null) {
					header = option.theme.defaultHeader;
				} else {
					if (option.theme.allowCustom === false) {
						header = option.theme.defaultHeader;
					}
				}

				var banner = themeStorageGet("theme-banner");
				if (banner === null) {
					banner = option.theme.banner;
				} else {
					if (option.theme.allowCustom === false) {
						banner = option.theme.banner;
					}
				}

				var autoHead = themeStorageGet("auto-head");
				if (autoHead === null) {
					autoHead = option.other.autoHead;
				} else {
					if (option.theme.allowCustom === false) {
						autoHead = option.other.autoHead;
					}
				}

				var muiltTab = themeStorageGet("muilt-tab");
				if (muiltTab === null) {
					muiltTab = option.tab.enable;
				} else {
					if (option.theme.allowCustom === false) {
						muiltTab = option.tab.enable;
					}
				}

				var control = themeStorageGet("control");
				if (control === null) {
					control = option.menu.control;
				} else {
					if (option.theme.allowCustom === false) {
						control = option.menu.control;
					}
				}

				var footer = themeStorageGet("footer");
				if (footer === null) {
					footer = option.other.footer;
				} else {
					if (option.theme.allowCustom === false) {
						footer = option.other.footer;
					}
				}

				var dark = themeStorageGet("dark");
				if (dark === null) {
					dark = option.theme.dark;
				} else {
					if (option.theme.allowCustom === false) {
						dark = option.theme.dark;
					}
				}

				themeStorageSet("muilt-tab", muiltTab);
				themeStorageSet("theme-banner", banner);
				themeStorageSet("theme-menu", menu);
				themeStorageSet("footer", footer);
				themeStorageSet("control", control);
				themeStorageSet("theme-header", header);
				themeStorageSet("auto-head", autoHead);
				themeStorageSet("dark", dark);
				this.menuSkin(menu);
				this.headerSkin(header);
				this.bannerSkin(banner);
				this.switchTheme(dark);
				this.footer(footer);
			}

			this.footer = function (footer) {
				var bodyDOM = $(".pear-admin .layui-body");
				var footerDOM = $(".pear-admin .layui-footer");
				if (footer === true || footer === "true") {
					footerDOM.removeClass("close");
					bodyDOM.css("height", "calc(100% - 105px)");
				} else {
					footerDOM.addClass("close");
					bodyDOM.css("height", "calc(100% - 60px)");
				}
			}

			this.bannerSkin = function (theme) {
				var pearAdmin = $(".pear-admin");
				pearAdmin.removeClass("banner-layout");
				if (theme === true || theme === "true") {
					pearAdmin.addClass("banner-layout");
				}
			}

			this.switchTheme = function (checked) {
				var $pearAdmin = $(".pear-admin");
				$pearAdmin.removeClass("pear-admin-dark");
				if (checked === true || checked === "true") {
					$pearAdmin.addClass("pear-admin-dark");
				}
			}

			this.menuSkin = function (theme) {
				var pearAdmin = $(".pear-admin .layui-side");
				pearAdmin.removeClass("light-theme").removeClass("dark-theme").removeClass("primary-theme").removeClass("navy-theme");
				pearAdmin.addClass(theme);
				$(".pear-admin").attr("data-menu-theme", theme);
			}

			this.headerSkin = function (theme) {
				var pearAdmin = $(".pear-admin .layui-header");
				pearAdmin.removeClass("dark-theme").removeClass("light-theme").removeClass("auto-theme").removeClass("side-theme");
				pearAdmin.addClass(theme);
				$(".pear-admin").attr("data-header-theme", theme);
			}

			/**
			 * 设置注销逻辑
			 * 
			 * @param callback 实现
			 */
			this.logout = function (callback) {
				if (callback != undefined) {
					logout = callback;
				}
			}

			/**
			 * @since Pear Admin 4.0.3
			 * 
			 * 刷新当前页面
			 */
			this.refresh = function () {
				var refreshBtn = $(".refresh a");
				refreshBtn.addClass("layui-anim layui-anim-rotate layui-anim-loop layui-icon-loading");
				refreshBtn.removeClass("layui-icon-refresh-1");
				if (isMuiltTab(configurationCache) === "true" || isMuiltTab(configurationCache) === true) pearAdmin.instances.tabPage.refresh(true);
				else pearAdmin.instances.page.refresh(true);
				setTimeout(function () {
					refreshBtn.removeClass("layui-anim layui-anim-rotate layui-anim-loop layui-icon-loading");
					refreshBtn.addClass("layui-icon-refresh-1");
				}, 600)
			}

			/**
			 * @since Pear Admin 4.0.3 
			 * 
			 * 切换内容页面
			 * 
			 * PS: tabPages 模式下，如果页面不存在则新增，反则仅做切换。
			 */
			this.changePage = function (data) {
				if (isMuiltTab(configurationCache) === "true" || isMuiltTab(configurationCache) === true) {
					pearAdmin.instances.tabPage.changePage({ id: data.id, title: data.title, url: data.url, type: data.type, close: true });
				} else {
					pearAdmin.instances.page.changePage({ href: data.url, type: data.type });
				}
			}

		};

		/**
		 * @since Pear Admin 4.0
		 * 
		 * 菜单折叠
		 */
		function collapse() {
			pearAdmin.instances.menu.collapse();
			var admin = $(".pear-admin");
			var left = $(".layui-icon-spread-left")
			var right = $(".layui-icon-shrink-right")
			if (admin.is(".pear-mini")) {
				left.addClass("layui-icon-shrink-right")
				left.removeClass("layui-icon-spread-left")
				admin.removeClass("pear-mini");
				pearAdmin.instances.menu.isCollapse = false;
			} else {
				right.addClass("layui-icon-spread-left")
				right.removeClass("layui-icon-shrink-right")
				admin.addClass("pear-mini");
				pearAdmin.instances.menu.isCollapse = true;
			}
		}

		/**
		 * @since Pear Admin 4.0
		 * 
		 * 使用 admin.logout(Function) 实现注销 
		 * 
		 * Promise<boolean> 作为返回值类型时，泛型内容为 true 时视为注销成功，则清除 pearAdmin.instances.tabPage 缓存
		 * 
		 * 否则视为注销失败，不做任何处置。
		 */
		body.on("click", ".logout", function () {
			var promise = logout();
			if (promise != undefined) {
				promise.then((asyncResult) => {
					if (asyncResult) {
						if (pearAdmin.instances.tabPage != undefined) {
							pearAdmin.instances.tabPage.clear();
						}
					}
				})
			} else {
				if (pearAdmin.instances.tabPage != undefined) {
					pearAdmin.instances.tabPage.clear();
				}
			}
		})

		body.on("click", ".collapse,.pear-cover", function () {
			collapse();
		});

		body.on("click", ".fullScreen", function () {
			if ($(this).hasClass("layui-icon-screen-restore")) {
				fullscreen.fullClose().then(function () {
					$(".fullScreen").eq(0).removeClass("layui-icon-screen-restore");
				});
			} else {
				fullscreen.fullScreen().then(function () {
					$(".fullScreen").eq(0).addClass("layui-icon-screen-restore");
				});
			}
		});

		body.on("click", '[user-menu-id]', function () {
			if (isMuiltTab(configurationCache) === "true" || isMuiltTab(configurationCache) === true) {
				pearAdmin.instances.tabPage.changePage({
					id: $(this).attr("user-menu-id"),
					title: $(this).attr("user-menu-title"),
					url: $(this).attr("user-menu-url"),
					close: true
				}, 300);
			} else {
				pearAdmin.instances.page.changePage({
					href: $(this).attr("user-menu-url"),
					type: "_component"
				}, true);
			}
		});

		body.on("click", ".theme-setting", function () {

			var menuThemes = [
				{ value: 'dark-theme', title: '深色', color: '#28333E' },
				{ value: 'light-theme', title: '浅色', color: '#ffffff' },
				{ value: 'primary-theme', title: '品牌色', color: 'var(--global-primary-color)' },
				{ value: 'navy-theme', title: '藏青', color: '#0f172a' }
			];
			var menuItem = '';
			$.each(menuThemes, function (i, item) {
				menuItem += '<li' + (i === 0 ? ' class="layui-this"' : '') + ' title="' + item.title +
					'" data-select-bgcolor="' + item.value + '">' +
					'<a href="javascript:;" data-skin="skin-blue" style="" class="clearfix full-opacity-hover">' +
					'<div><span style="display:block; width: 20%; float: left; height: 12px; background: ' + item.color + ';"></span><span style="display:block; width: 80%; float: left; height: 12px; background: white;"></span></div>' +
					'<div><span style="display:block; width: 20%; float: left; height: 40px; background: ' + item.color + ';"></span><span style="display:block; width: 80%; float: left; height: 40px; background: #f4f5f7;"></span></div>' +
					'</a>' +
					'</li>';
			});

			var menuHtml =
				'<div class="pearone-color">\n' +
				'<div class="color-title">菜单风格</div>\n' +
				'<div class="color-content">\n' +
				'<ul>\n' + menuItem + '</ul>\n' +
				'</div>\n' +
				'</div>';

			var headerThemes = [
				{ value: 'light-theme', title: '浅色', logo: '#28333E', bar: '#ffffff', side: '#28333E' },
				{ value: 'dark-theme', title: '深色', logo: '#28333E', bar: '#28333E', side: '#28333E' },
				{ value: 'auto-theme', title: '品牌色', logo: '#28333E', bar: 'var(--global-primary-color)', side: '#28333E' },
				{ value: 'side-theme', title: '跟随侧栏', logo: 'var(--menu-logo-bg)', bar: 'var(--menu-bg)', side: 'var(--menu-bg)' }
			];
			var headItem = '';
			$.each(headerThemes, function (i, item) {
				headItem += '<li' + (i === 0 ? ' class="layui-this"' : '') + ' title="' + item.title +
					'" data-select-header="' + item.value + '">' +
					'<a href="javascript:;" data-skin="skin-blue" style="" class="clearfix full-opacity-hover">' +
					'<div><span style="display:block; width: 20%; float: left; height: 12px; background: ' + item.logo + ';"></span><span style="display:block; width: 80%; float: left; height: 12px; background: ' + item.bar + ';"></span></div>' +
					'<div><span style="display:block; width: 20%; float: left; height: 40px; background: ' + item.side + ';"></span><span style="display:block; width: 80%; float: left; height: 40px; background: #f4f5f7;"></span></div>' +
					'</a>' +
					'</li>';
			});

			var headHtml =
				'<div class="pearone-color">\n' +
				'<div class="color-title">顶栏风格</div>\n' +
				'<div class="color-content">\n' +
				'<ul>\n' + headItem + '</ul>\n' +
				'</div>\n' +
				'</div>';

			var moreItem =
				'<div class="layui-form-item"><div class="layui-input-inline" style="width:200px;"><input type="checkbox" name="control" lay-filter="control" lay-skin="switch"></div><span class="set-text">菜单分割</span></div>';

			moreItem +=
				'<div class="layui-form-item"><div class="layui-input-inline" style="width:200px;"><input type="checkbox" name="muilt-tab" lay-filter="muilt-tab" lay-skin="switch"></div><span class="set-text">多选项卡</span></div>';

			moreItem +=
				'<div class="layui-form-item"><div class="layui-input-inline" style="width:200px;"><input type="checkbox" name="banner" lay-filter="banner" lay-skin="switch"></div><span class="set-text">通栏布局</span></div>';

			moreItem +=
				'<div class="layui-form-item"><div class="layui-input-inline" style="width:200px;"><input type="checkbox" name="footer" lay-filter="footer" lay-skin="switch"></div><span class="set-text">开启页脚</span></div>';

			moreItem +=
				'<div class="layui-form-item"><div class="layui-input-inline" style="width:200px;"><input type="checkbox" name="dark" lay-filter="dark" lay-skin="switch"></div><span class="set-text">夜间模式</span></div>';

			var moreHtml = '<br><div class="pearone-color">\n' +
				'<div class="color-title">更多设置</div>\n' +
				'<div class="color-content">\n' +
				'<form class="layui-form">\n' + moreItem + '</form>\n' +
				'</div>\n' +
				'</div>';

			layer.open({
				type: 1,
				offset: 'r',
				area: ['320px', '100%'],
				title: false,
				shade: 0.1,
				closeBtn: 0,
                shadeClose: true,
				anim: 'slideLeft',
				move: false,
				content: buildColorHtml() + menuHtml + headHtml + moreHtml,
				success: function (layero, index) {

					form.render();

					var color = themeStorageGet("theme-color");
					var menu = themeStorageGet("theme-menu");
					var header = themeStorageGet("theme-header");

					if (color !== "null") {
						$(".select-color-item").removeClass("layui-icon").removeClass("layui-icon-ok");
						$("*[color-id='" + color + "']").addClass("layui-icon").addClass("layui-icon-ok");
					}

					if (menu !== "null") {
						$("*[data-select-bgcolor]").removeClass("layui-this");
						$("[data-select-bgcolor='" + menu + "']").addClass("layui-this");
					}

					if (header !== "null") {
						$("*[data-select-header]").removeClass("layui-this");
						$("[data-select-header='" + header + "']").addClass("layui-this");
					}

					form.on('switch(control)', function (data) {
						themeStorageSet("control", this.checked);
						window.location.reload();
					})

					form.on('switch(muilt-tab)', function (data) {
						themeStorageSet("muilt-tab", this.checked);
						window.location.reload();
					})

					form.on('switch(auto-head)', function (data) {
						themeStorageSet("auto-head", this.checked);
						pearAdmin.changeTheme();
					})

					form.on('switch(banner)', function (data) {
						themeStorageSet("theme-banner", this.checked);
						pearAdmin.bannerSkin(this.checked);
					})

					form.on('switch(footer)', function (data) {
						themeStorageSet("footer", this.checked);
						pearAdmin.footer(this.checked);
					})

					form.on('switch(dark)', function (data) {
						themeStorageSet("dark", this.checked);
						pearAdmin.switchTheme(this.checked);
					})

					if (themeStorageGet('theme-banner') === 'true') {
						$('input[name="banner"]').attr('checked', 'checked')
					} else {
						$('input[name="banner"]').removeAttr('checked')
					}

					if (themeStorageGet('control') === 'true') {
						$('input[name="control"]').attr('checked', 'checked')
					} else {
						$('input[name="control"]').removeAttr('checked')
					}

					if (themeStorageGet('muilt-tab') === 'true') {
						$('input[name="muilt-tab"]').attr('checked', 'checked')
					} else {
						$('input[name="muilt-tab"]').removeAttr('checked')
					}

					if (themeStorageGet('footer') === 'true') {
						$('input[name="footer"]').attr('checked', 'checked')
					} else {
						$('input[name="footer"]').removeAttr('checked')
					}

					if (themeStorageGet('dark') === 'true') {
						$('input[name="dark"]').attr('checked', 'checked')
					} else {
						$('input[name="dark"]').removeAttr('checked')
					}

					form.render('checkbox');
				}
			});
		});

		body.on('click', '[data-select-bgcolor]', function () {
			var theme = $(this).attr('data-select-bgcolor');
			$('[data-select-bgcolor]').removeClass("layui-this");
			$(this).addClass("layui-this");
			themeStorageSet("theme-menu", theme);
			pearAdmin.menuSkin(theme);
		});

		body.on('click', '[data-select-header]', function () {
			var headerColor = $(this).attr('data-select-header');
			$('[data-select-header]').removeClass("layui-this");
			$(this).addClass("layui-this");
			themeStorageSet("theme-header", headerColor);
			if (headerColor == "auto-theme") {
				themeStorageSet("auto-head", true);
				pearAdmin.changeTheme();
			} else {
				themeStorageSet("auto-head", false);
				pearAdmin.changeTheme();
			}
			pearAdmin.headerSkin(headerColor);
		});

		body.on('click', '.select-color-item', function () {
			$(".select-color-item").removeClass("layui-icon").removeClass("layui-icon-ok");
			$(this).addClass("layui-icon").addClass("layui-icon-ok");
			var colorId = $(".select-color-item.layui-icon-ok").attr("color-id");
			var currentColor = getColorById(colorId);
			themeStorageSet("theme-color", currentColor.id);
			themeStorageSet("theme-color-color", currentColor.color);
			themeStorageSet("theme-color-second", currentColor.second);
			pearAdmin.changeTheme();
		});

		function getColorById(id) {
			var color;
			var flag = false;
			$.each(configurationCache.colors, function (i, value) {
				if (value.id === id) {
					color = value;
					flag = true;
				}
			})
			if (flag === false || configurationCache.theme.allowCustom === false) {
				$.each(configurationCache.colors, function (i, value) {
					if (value.id === configurationCache.theme.defaultColor) {
						color = value;
					}
				})
			}
			return color;
		}

		function buildColorHtml() {
			var colors = "";
			$.each(configurationCache.colors, function (i, value) {
				var colorName = value.name || ('颜色 ' + value.id);
				var textColors = themeTextColors(value.color);
				var contrastStyle = textColors ? (";color:" + textColors.contrast) : "";
				colors += "<span class='select-color-item' color-id='" + value.id + "' title='" + colorName +
					"' aria-label='" + colorName + "' style='background-color:" + value.color + contrastStyle + ";'></span>";
			})
			return "<div class='select-color'><div class='select-color-title'>主题颜色</div><div class='select-color-content'>" +
				colors + "</div></div>"
		}

		function compatible() {
			if ($(window).width() <= 768) {
				collapse()
			}
		}

		function isControl(option) {
			if (option.theme.allowCustom) {
				if (themeStorageGet("control") != null) {
					return themeStorageGet("control")
				} else {
					return option.menu.control
				}
			} else {
				return option.menu.control
			}
		}

		function isMuiltTab(option) {
			if (option.theme.allowCustom) {
				if (themeStorageGet("muilt-tab") != null) {
					return themeStorageGet("muilt-tab")
				} else {
					return option.tab.enable
				}
			} else {
				return option.tab.enable
			}
		}

		window.onresize = function () {
			if (!fullscreen.isFullscreen()) {
				$(".fullScreen").eq(0).removeClass("layui-icon-screen-restore");
			}
		}

		$(window).on('resize', tools.debounce(function () {
			if (pearAdmin.instances.menu && !pearAdmin.instances.menu.isCollapse && $(window).width() <= 768) {
				collapse();
			}
		}, 50));

		exports('admin', pearAdmin);
	})