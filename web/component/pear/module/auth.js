layui.define(['jquery', 'layer'], function (exports) {
	"use strict";

	/**
	 * @since Lula Admin 4.0
	 *
	 * 后台认证与同源请求公共接口
	 * 后端接口默认前缀 /api/admin, 响应 { code, success, msg, data }
	 * 接口前缀可通过配置 api.base 调用 setApiBase(base) 覆盖 (跨源需后端 CORS/可信 Origin 配合)
	 */
	var MOD_NAME = 'auth',
		$ = layui.jquery,
		layer = layui.layer,
		API_BASE = '/api/admin',
		redirecting = false,
		currentUser = null,
		currentSite = null;

	/**
	 * 规范化接口基础前缀: 去除首尾空白和末尾斜杠; 缺省/空恢复同源 /api/admin
	 */
	function normalizeApiBase(base) {
		if (typeof base !== 'string') {
			return '/api/admin';
		}
		var value = base.replace(/^\s+|\s+$/g, '');
		if (value === '') {
			return '/api/admin';
		}
		value = value.replace(/\/+$/, '');
		return value || '/api/admin';
	}

	/**
	 * 解析失败响应
	 */
	function parseError(xhr) {
		var body = xhr.responseJSON;
		if (!body && xhr.responseText) {
			try {
				body = JSON.parse(xhr.responseText);
			} catch (e) {
				body = null;
			}
		}
		body = body || {};
		return {
			code: body.code || xhr.status || 500,
			success: false,
			msg: body.msg || '请求失败',
			data: body.data === undefined ? null : body.data
		};
	}

	/**
	 * 解析登录后跳转地址, 仅允许同源相对路径
	 */
	function resolveRedirect(raw) {
		if (raw === undefined || raw === null) {
			var match = /[?&]redirect=([^&]*)/.exec(location.search || '');
			if (match) {
				try {
					raw = decodeURIComponent(match[1].replace(/\+/g, ' '));
				} catch (e) {
					raw = null;
				}
			}
		}
		if (typeof raw !== 'string' || raw === '') {
			return '/';
		}
		if (raw.charAt(0) !== '/' || raw.charAt(1) === '/' || raw.charAt(1) === '\\') {
			return '/';
		}
		if (/[\r\n\t]/.test(raw)) {
			return '/';
		}
		if (/^\/(login\.html|init\.html)([?#]|$)/.test(raw)) {
			return '/';
		}
		return raw;
	}

	/**
	 * 会话失效: 弹窗提示并禁止当前页面操作, 3 秒后跳转登录页 (同一页面只跳一次)
	 */
	function redirectToLogin() {
		if (redirecting) {
			return;
		}
		redirecting = true;
		try {
			var admin = layui.admin;
			if (admin && typeof admin.clearTabs === 'function') {
				admin.clearTabs();
			}
		} catch (e) { }
		var current = location.pathname + location.search;
		var target = '/login.html';
		if (current !== '/' && current !== '/index.html' &&
			current.indexOf('/login.html') !== 0 && current.indexOf('/init.html') !== 0) {
			target += '?redirect=' + encodeURIComponent(current);
		}

		var countdown = 3;
		var timer = null;
		var finished = false;

		function blockInput(event) {
			event.preventDefault();
			event.stopPropagation();
		}

		function finish() {
			if (finished) {
				return;
			}
			finished = true;
			document.removeEventListener('keydown', blockInput, true);
			if (timer) {
				clearInterval(timer);
				timer = null;
			}
			location.replace(target);
		}

		try {
			layer.open({
				type: 1,
				title: '登录已过期',
				area: ['360px', 'auto'],
				shade: 0.5,
				shadeClose: false,
				closeBtn: 0,
				resize: false,
				move: false,
				anim: 0,
				content: '<div style="padding: 24px 24px 22px; text-align: center; line-height: 1.9;">' +
					'<div style="font-size: 16px; font-weight: 600; margin-bottom: 6px;">登录状态已失效</div>' +
					'<div style="font-size: 13px;">当前页面已禁止操作，将于 <span id="authExpiredCountdown" style="font-weight: 600;">3</span> 秒后跳转登录页</div>' +
					'</div>',
				success: function () {
					// 弹窗期间禁止键盘操作 (鼠标/触摸由遮罩层拦截)
					document.addEventListener('keydown', blockInput, true);
					timer = setInterval(function () {
						countdown -= 1;
						if (countdown <= 0) {
							finish();
							return;
						}
						var $countdown = $('#authExpiredCountdown');
						if ($countdown.length) {
							$countdown.text(countdown);
						}
					}, 1000);
				},
				end: function () {
					finish();
				}
			});
		} catch (e) {
			finish();
		}
	}

	/**
	 * 请求封装
	 * @param {string} method HTTP 方法
	 * @param {string} path 相对于 /api/admin 的路径
	 * @param {object|null} data 请求体 (JSON)
	 * @param {object} options { auth: false 时不自动处理 401 }
	 * @returns {Promise}
	 */
	function request(method, path, data, options) {
		options = options || {};
		var settings = {
			url: API_BASE + path,
			type: method || 'GET',
			dataType: 'json',
			// 跨源时携带会话 Cookie (同源无副作用)
			xhrFields: {
				withCredentials: true
			},
			headers: {
				'X-Requested-With': 'XMLHttpRequest'
			}
		};
		if (data !== undefined && data !== null) {
			settings.contentType = 'application/json; charset=utf-8';
			settings.data = JSON.stringify(data);
		}
		return new Promise(function (resolve, reject) {
			$.ajax(settings).done(function (res) {
				if (res && res.code !== undefined && res.code !== 200) {
					reject({
						code: res.code,
						success: false,
						msg: res.msg || '请求失败',
						data: res.data === undefined ? null : res.data
					});
					return;
				}
				resolve(res ? res.data : null);
			}).fail(function (xhr) {
				var err = parseError(xhr);
				if (xhr.status === 401 && options.auth !== false) {
					redirectToLogin();
				}
				reject(err);
			});
		});
	}

	var auth = {
		/**
		 * 通用请求: 返回 Promise<data>, 失败 reject { code, success, msg, data }
		 */
		request: function (method, path, data, options) {
			return request(method, path, data, options);
		},
		get: function (path, options) {
			return request('GET', path, null, options);
		},
		post: function (path, data, options) {
			return request('POST', path, data, options);
		},
		/** 设置后端接口基础前缀 (空/缺省恢复同源 /api/admin) */
		setApiBase: function (base) {
			API_BASE = normalizeApiBase(base);
			return API_BASE;
		},
		/** 获取当前后端接口基础前缀 */
		getApiBase: function () {
			return API_BASE;
		},
		/** 查询系统初始化状态 */
		initStatus: function () {
			return request('GET', '/init', null, { auth: false });
		},
		/** 初始化管理员: { initToken, username, password } */
		initAdmin: function (payload) {
			return request('POST', '/init', payload, { auth: false });
		},
		/** 获取登录一次性 nonce 与图形验证码图片 (同时下发登录绑定 Cookie); 传 prevNonce 时作废旧 challenge */
		loginInit: function (prevNonce) {
			var path = '/login-init';
			if (typeof prevNonce === 'string' && prevNonce !== '') {
				path += '?nonce=' + encodeURIComponent(prevNonce);
			}
			return request('GET', path, null, { auth: false });
		},
		/** 登录: { username, password, nonce, captcha } */
		login: function (payload) {
			return request('POST', '/login', payload, { auth: false });
		},
		/** 注销当前会话 */
		logout: function () {
			return request('POST', '/logout', null, { auth: false });
		},
		/** 当前登录用户信息 (401 自动跳转登录); 成功后缓存供 hasPerm 使用 */
		me: function () {
			return request('GET', '/me').then(function (data) {
				if (data && data.user) {
					currentUser = data.user;
				}
				return data;
			});
		},
		/** 当前用户可见菜单 (401 自动跳转登录) */
		menu: function () {
			return request('GET', '/menu');
		},
		/** 首页初始化聚合数据: 一次请求返回 { user, menus, site }, 并缓存当前用户供 hasPerm 使用 */
		bootstrap: function () {
			return request('GET', '/bootstrap').then(function (data) {
				if (data && data.user) {
					currentUser = data.user;
				}
				if (data && data.site) {
					currentSite = data.site;
				}
				return data || {};
			});
		},
		/** 站点信息 (需登录, 所有已登录用户可读): { site_name, announcement } */
		siteInfo: function () {
			return request('GET', '/site');
		},
		/** 站点公开信息 (无需登录): { site_name }, 供登录/初始化页显示站点名称 */
		publicSiteInfo: function () {
			return request('GET', '/site/public', null, { auth: false });
		},
		/** 获取已缓存的当前用户信息 (未调用过 me()/bootstrap() 时为 null) */
		currentUser: function () {
			return currentUser;
		},
		/** 获取已缓存的站点信息 (bootstrap() 成功后可用; 未加载时为 null) */
		currentSite: function () {
			return currentSite;
		},
		/** 是否具备指定权限码 (超管恒为 true; 需先调用 me()) */
		hasPerm: function (code) {
			if (!currentUser) {
				return false;
			}
			if (currentUser.is_super === true) {
				return true;
			}
			var permissions = currentUser.permissions || [];
			return permissions.indexOf(code) !== -1;
		},
		/** 是否具备任一权限码 */
		hasAnyPerm: function (codes) {
			if (!currentUser) {
				return false;
			}
			if (currentUser.is_super === true) {
				return true;
			}
			var permissions = currentUser.permissions || [];
			for (var i = 0; i < codes.length; i++) {
				if (permissions.indexOf(codes[i]) !== -1) {
					return true;
				}
			}
			return false;
		},
		/** 清除缓存的当前用户信息 */
		clearCurrentUser: function () {
			currentUser = null;
			currentSite = null;
		},
		/** 解析登录后安全跳转地址 */
		resolveRedirect: resolveRedirect,
		/** 主动跳转登录页 */
		redirectToLogin: redirectToLogin
	};

	exports(MOD_NAME, auth);
});
