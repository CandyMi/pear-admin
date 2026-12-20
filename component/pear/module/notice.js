layui.define(['jquery'], function (exports) {
	"use strict";

	/**
	 * @since Pear Admin 4.0
	 *
	 * 轻量级 Toast Notification 通知组件 (基于 layui jquery 模块封装)
	 * 样式: component/pear/css/module/notice.css (已由 component/pear/css/pear.css 引入)
	 */
	var MOD_NAME = 'notice';
	var $ = layui.jquery;

	var TYPES = ['info', 'success', 'warning', 'error', 'loading'];

	// 类型图标 (layui 内置图标)
	var ICONS = {
		info: 'layui-icon-tips',
		success: 'layui-icon-ok-circle',
		warning: 'layui-icon-tips-fill',
		error: 'layui-icon-close-fill',
		loading: 'layui-icon-loading'
	};

	// 位置别名 (兼容 toast 模块的驼峰写法)
	var POSITIONS = {
		topright: 'top-right',
		topleft: 'top-left',
		topcenter: 'top-center',
		bottomright: 'bottom-right',
		bottomleft: 'bottom-left',
		bottomcenter: 'bottom-center'
	};

	var DEFAULTS = {
		id: null,
		type: 'info',
		title: '',
		message: '',
		position: 'top-right',
		timeout: 3000,
		close: true,
		progress: false,
		pauseOnHover: true,
		closeOnClick: false,
		maxCount: 5,
		className: '',
		html: false,
		buttons: [],
		onClose: null
	};

	var seed = 0;
	var instances = []; // 按创建顺序保存实例, 用于同位置的数量控制
	var containers = {}; // position -> jQuery 容器

	function normalizePosition(value) {
		if (!value) {
			return DEFAULTS.position;
		}
		var key = String(value).replace(/[-_\s]/g, '').toLowerCase();
		return POSITIONS[key] || DEFAULTS.position;
	}

	function normalizeType(value) {
		return $.inArray(value, TYPES) > -1 ? value : 'info';
	}

	// 归一化配置项
	function normalize(options) {
		var raw = options || {};
		var opt = $.extend({}, DEFAULTS, raw);
		opt.type = normalizeType(opt.type);
		opt.position = normalizePosition(opt.position);
		// timeout 未传时: loading 默认不自动关闭, 其它类型使用默认值
		if (raw.timeout === undefined || raw.timeout === null) {
			opt.timeout = opt.type === 'loading' ? 0 : DEFAULTS.timeout;
		}
		opt.timeout = Number(opt.timeout);
		if (!isFinite(opt.timeout) || opt.timeout < 0) {
			opt.timeout = 0;
		}
		opt.maxCount = Number(opt.maxCount);
		if (!isFinite(opt.maxCount) || opt.maxCount < 0) {
			opt.maxCount = DEFAULTS.maxCount;
		}
		opt.title = opt.title === undefined || opt.title === null ? '' : String(opt.title);
		opt.message = opt.message === undefined || opt.message === null ? '' : String(opt.message);
		opt.className = opt.className ? String(opt.className) : '';
		if (!$.isArray(opt.buttons)) {
			opt.buttons = [];
		}
		return opt;
	}

	function setContent($elem, value, isHtml) {
		if (isHtml) {
			$elem.html(value);
		} else {
			$elem.text(value);
		}
	}

	// 获取 (必要时创建) 指定位置的容器
	function getContainer(position) {
		var $container = containers[position];
		if ($container && $.contains(document.body, $container[0])) {
			return $container;
		}
		$container = $('<div class="pear-notice-container"></div>')
			.attr('data-position', position)
			.appendTo(document.body);
		containers[position] = $container;
		return $container;
	}

	function findInstance(id) {
		if (!id) {
			return null;
		}
		id = String(id);
		for (var i = 0; i < instances.length; i++) {
			if (instances[i].id === id && !instances[i].closed) {
				return instances[i];
			}
		}
		return null;
	}

	// 超出同位置最大数量时, 移除最早的通知
	function trimByMaxCount(position, maxCount, current) {
		if (!maxCount || maxCount < 1) {
			return;
		}
		var list = [];
		for (var i = 0; i < instances.length; i++) {
			if (!instances[i].closed && instances[i].options.position === position) {
				list.push(instances[i]);
			}
		}
		while (list.length > maxCount) {
			var oldest = list.shift();
			if (oldest === current) {
				break;
			}
			closeInstance(oldest, true);
		}
	}

	// 构建/更新通知 DOM
	function render(instance) {
		var opt = instance.options;
		var $el = instance.$el;
		if (!$el) {
			$el = $('<div></div>').attr('id', instance.id);
			instance.$el = $el;
		}
		var className = 'pear-notice' + (opt.className ? ' ' + opt.className : '') +
			(opt.type === 'loading' ? ' pear-notice-loading' : '');
		$el.attr('class', className).attr('data-type', opt.type);
		$el.toggleClass('pear-notice-hover-pause', !!opt.pauseOnHover && opt.timeout > 0);
		$el.empty();

		// 类型图标
		var $icon = $('<span class="pear-notice-icon"></span>').appendTo($el);
		$('<i class="layui-icon"></i>').addClass(ICONS[opt.type]).appendTo($icon);

		// 文本内容
		var $body = $('<div class="pear-notice-body"></div>').appendTo($el);
		if (opt.title) {
			setContent($('<div class="pear-notice-title"></div>').appendTo($body), opt.title, opt.html);
		}
		if (opt.message) {
			setContent($('<div class="pear-notice-message"></div>').appendTo($body), opt.message, opt.html);
		}

		// 操作按钮
		if (opt.buttons.length) {
			var $actions = $('<div class="pear-notice-actions"></div>').appendTo($body);
			$.each(opt.buttons, function (index, button) {
				if (!button || !button.text) {
					return;
				}
				$('<button type="button" class="pear-notice-btn"></button>')
					.addClass(button.type === 'primary' ? 'pear-notice-btn-primary' : '')
					.text(button.text)
					.on('click', function (e) {
						e.stopPropagation();
						if (typeof button.onClick === 'function') {
							button.onClick(instance.api);
						}
					})
					.appendTo($actions);
			});
			if (!$actions.children().length) {
				$actions.remove();
			}
		}

		// 关闭按钮
		if (opt.close) {
			$('<button type="button" class="pear-notice-close" aria-label="关闭"></button>')
				.append('<i class="layui-icon layui-icon-close"></i>')
				.on('click', function (e) {
					e.stopPropagation();
					closeInstance(instance);
				})
				.appendTo($el);
		}

		// 自动关闭进度条 (CSS 动画驱动, 悬停时由 animation-play-state 暂停)
		if (opt.progress && opt.timeout > 0) {
			$('<div class="pear-notice-progress"></div>')
				.append($('<div class="pear-notice-progress-bar"></div>').css('animation-duration', opt.timeout + 'ms'))
				.appendTo($el);
		}
	}

	function startTimer(instance) {
		clearTimeout(instance.timer);
		instance.timer = null;
		if (instance.closed || !instance.options.timeout || instance.remaining <= 0) {
			return;
		}
		instance.startTime = new Date().getTime();
		instance.timer = setTimeout(function () {
			instance.timer = null;
			closeInstance(instance);
		}, instance.remaining);
	}

	function pauseTimer(instance) {
		if (!instance.timer) {
			return;
		}
		clearTimeout(instance.timer);
		instance.timer = null;
		instance.remaining -= new Date().getTime() - instance.startTime;
		if (instance.remaining < 0) {
			instance.remaining = 0;
		}
	}

	function resumeTimer(instance) {
		if (instance.closed || instance.timer || !instance.options.timeout) {
			return;
		}
		if (instance.remaining <= 0) {
			closeInstance(instance);
			return;
		}
		startTimer(instance);
	}

	function closeInstance(instance, immediate) {
		if (!instance || instance.closed) {
			return;
		}
		instance.closed = true;
		clearTimeout(instance.timer);
		instance.timer = null;

		var $el = instance.$el;
		var finish = function () {
			if ($el) {
				$el.remove();
			}
			var index = $.inArray(instance, instances);
			if (index > -1) {
				instances.splice(index, 1);
			}
			if (typeof instance.options.onClose === 'function') {
				instance.options.onClose(instance.api);
			}
		};

		if (!$el || immediate) {
			finish();
			return;
		}
		// 播放退出动画后再移除 DOM (时长与 notice.css 中 transition 一致)
		$el.addClass('pear-notice-leave');
		setTimeout(finish, 200);
	}

	function updateInstance(instance, next) {
		if (!instance || instance.closed) {
			return;
		}
		var nextOptions = next || {};
		var merged = $.extend({}, instance.options, nextOptions);
		// 由 loading 更新为其它类型且未指定 timeout 时, 恢复默认自动关闭时长
		if (nextOptions.type && nextOptions.type !== 'loading' && nextOptions.timeout === undefined && merged.timeout === 0) {
			merged.timeout = DEFAULTS.timeout;
		}
		var opt = normalize(merged);
		opt.id = instance.options.id; // id 不允许在 update 中修改
		var positionChanged = opt.position !== instance.options.position;
		instance.options = opt;

		render(instance);
		if (positionChanged) {
			getContainer(opt.position).append(instance.$el);
			trimByMaxCount(opt.position, opt.maxCount, instance);
		}
		// update 后重新计时
		instance.remaining = opt.timeout;
		startTimer(instance);
	}

	function closeAllInstances(position, immediate) {
		var pos = position ? normalizePosition(position) : '';
		var copy = instances.slice();
		for (var i = 0; i < copy.length; i++) {
			if (copy[i].closed) {
				continue;
			}
			if (!pos || copy[i].options.position === pos) {
				closeInstance(copy[i], immediate);
			}
		}
	}

	var notice = {
		// 读取/合并全局默认配置
		config: function (options) {
			if (options && $.isPlainObject(options)) {
				$.extend(DEFAULTS, options);
			}
			return $.extend({}, DEFAULTS);
		},
		// 展示一条通知, 返回实例对象 { id, close(), update(options) }
		show: function (options) {
			if (typeof options === 'string') {
				options = { message: options };
			}
			var opt = normalize(options);
			// 自定义 id 已存在时先移除旧通知
			if (opt.id) {
				var exists = findInstance(opt.id);
				if (exists) {
					closeInstance(exists, true);
				}
			}
			var instance = {
				id: opt.id ? String(opt.id) : ('pear-notice-' + (++seed)),
				options: opt,
				closed: false,
				timer: null,
				startTime: 0,
				remaining: opt.timeout,
				$el: null,
				api: null
			};
			instance.api = {
				id: instance.id,
				close: function () {
					closeInstance(instance);
					return instance.api;
				},
				update: function (next) {
					updateInstance(instance, next);
					return instance.api;
				}
			};
			instances.push(instance);
			trimByMaxCount(opt.position, opt.maxCount, instance);

			render(instance);
			// 事件在实例创建时绑定一次, 处理函数读取最新的 options
			instance.$el.on('mouseenter', function () {
				if (instance.options.pauseOnHover) {
					pauseTimer(instance);
				}
			}).on('mouseleave', function () {
				if (instance.options.pauseOnHover) {
					resumeTimer(instance);
				}
			}).on('click', function () {
				if (instance.options.closeOnClick) {
					closeInstance(instance);
				}
			});
			getContainer(opt.position).append(instance.$el);
			startTimer(instance);
			return instance.api;
		},
		// 关闭指定通知 (id 或实例对象)
		close: function (target) {
			var id = target && typeof target === 'object' ? target.id : target;
			var instance = findInstance(id);
			if (!instance) {
				return false;
			}
			closeInstance(instance);
			return true;
		},
		// 关闭全部通知, 可指定位置
		closeAll: function (position) {
			closeAllInstances(position, false);
			return notice;
		},
		// 立即移除全部通知与容器
		destroy: function () {
			closeAllInstances('', true);
			for (var position in containers) {
				if (Object.prototype.hasOwnProperty.call(containers, position)) {
					containers[position].remove();
				}
			}
			containers = {};
			instances = [];
			return notice;
		}
	};

	// 便捷方法: notice.info / success / warning / error / loading
	$.each(TYPES, function (index, type) {
		notice[type] = function (message, options) {
			if ($.isPlainObject(message)) {
				options = $.extend({}, message, options || {});
			} else if (message !== undefined && message !== null) {
				options = $.extend({}, options || {}, { message: message });
			} else {
				options = $.extend({}, options || {});
			}
			options.type = type;
			return notice.show(options);
		};
	});

	exports(MOD_NAME, notice);
});
