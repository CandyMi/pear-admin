layui.define(['jquery', 'qrcodeCore'], function (exports) {
	"use strict";

	/**
	 * @since Pear Admin 4.0
	 *
	 * 二维码生成组件 (基于 qrcode-generator 内核)
	 * 样式: component/pear/css/module/qrcode.css (已由 component/pear/css/pear.css 引入)
	 * 内核: component/pear/module/extends/qrcode.js (qrcode-generator 2.0.4, 仅末尾追加 Layui 注册)
	 */
	var MOD_NAME = 'qrcode';
	var $ = layui.jquery;
	var core = layui.qrcodeCore;

	// UTF-8 字节编码: 避免中文/emoji 乱码 (内核默认 default 会截断多字节字符)
	if (core && core.stringToBytesFuncs && core.stringToBytesFuncs['UTF-8']) {
		core.stringToBytes = core.stringToBytesFuncs['UTF-8'];
	}

	var LEVELS = { L: true, M: true, Q: true, H: true };

	var DEFAULTS = {
		elem: null,
		text: '',
		size: 200,
		level: 'M',
		margin: 4,
		fgColor: '#000000',
		bgColor: '#ffffff',
		logo: '',
		logoSize: 0.22,
		logoCors: false,
		onLogoLoaded: null,
		onLogoError: null
	};

	// 取设备像素比, 限制在 1~3 避免导出图片过大
	function getDpr() {
		var dpr = window.devicePixelRatio || 1;
		return Math.max(1, Math.min(3, dpr));
	}

	// 归一化配置项
	function normalize(opt) {
		var size = Number(opt.size);
		opt.size = isFinite(size) && size > 0 ? Math.round(size) : 200;
		var margin = Number(opt.margin);
		opt.margin = isFinite(margin) && margin >= 0 ? Math.floor(margin) : 4;
		var logoSize = Number(opt.logoSize);
		opt.logoSize = isFinite(logoSize) && logoSize > 0 ? Math.min(0.35, Math.max(0.05, logoSize)) : 0.22;
		if (!LEVELS[opt.level]) {
			opt.level = 'M';
		}
		return opt;
	}

	// 生成二维码矩阵
	function buildModel(text, level) {
		try {
			var model = core(0, level);
			model.addData(text, 'Byte');
			model.make();
			return model;
		} catch (err) {
			throw new Error('qrcode: 内容过长，超出当前纠错等级的容量');
		}
	}

	// 绘制到 Canvas (按设备像素比放大保证清晰; 先铺背景色再画深色模块)
	function createCanvas(model, opt) {
		var count = model.getModuleCount();
		var margin = opt.margin;
		var total = count + margin * 2;
		var dpr = getDpr();
		var px = Math.max(1, Math.round(opt.size * dpr));
		var scale = px / total;
		var fg = opt.fgColor || '#000000';
		var bg = opt.bgColor || '#ffffff';

		var canvas = document.createElement('canvas');
		canvas.width = px;
		canvas.height = px;

		var ctx = canvas.getContext('2d');
		ctx.fillStyle = bg;
		ctx.fillRect(0, 0, px, px);
		ctx.fillStyle = fg;
		for (var row = 0; row < count; row++) {
			for (var col = 0; col < count; col++) {
				if (!model.isDark(row, col)) {
					continue;
				}
				var x0 = Math.round((col + margin) * scale);
				var y0 = Math.round((row + margin) * scale);
				var x1 = Math.round((col + margin + 1) * scale);
				var y1 = Math.round((row + margin + 1) * scale);
				ctx.fillRect(x0, y0, Math.max(1, x1 - x0), Math.max(1, y1 - y0));
			}
		}
		return canvas;
	}

	// 在画布中心绘制 logo (加背景色衬底提升可识别度)
	function paintLogo(canvas, img, opt) {
		if (!canvas || !img) {
			return;
		}
		var px = canvas.width;
		var box = Math.round(px * opt.logoSize);
		if (box <= 0) {
			return;
		}
		var pad = Math.max(1, Math.round(box * 0.08));
		var x = Math.round((px - box) / 2);
		var y = Math.round((px - box) / 2);
		var ctx = canvas.getContext('2d');

		ctx.fillStyle = opt.bgColor || '#ffffff';
		ctx.fillRect(x - pad, y - pad, box + pad * 2, box + pad * 2);

		var iw = img.naturalWidth || img.width || 1;
		var ih = img.naturalHeight || img.height || 1;
		var ratio = Math.min(box / iw, box / ih);
		var dw = Math.max(1, Math.round(iw * ratio));
		var dh = Math.max(1, Math.round(ih * ratio));
		ctx.drawImage(img, x + Math.round((box - dw) / 2), y + Math.round((box - dh) / 2), dw, dh);
	}

	// 加载 logo 图片 (同源或 data URL; 跨域需服务端允许 CORS 并设置 logoCors: true)
	Qrcode.prototype._loadLogo = function (src) {
		var self = this;
		this._logoState = 1;
		var token = ++this._logoToken;
		var img = new Image();
		img.onload = function () {
			if (self._destroyed || token !== self._logoToken) {
				return;
			}
			self._logoImg = img;
			self._logoState = 2;
			if (self.canvas) {
				paintLogo(self.canvas, img, self.option);
			}
			if (typeof self.option.onLogoLoaded === 'function') {
				self.option.onLogoLoaded(self);
			}
		};
		img.onerror = function () {
			if (self._destroyed || token !== self._logoToken) {
				return;
			}
			self._logoState = 3;
			if (typeof self.option.onLogoError === 'function') {
				self.option.onLogoError(src, self);
			} else if (window.console && console.warn) {
				console.warn('qrcode: logo 加载失败，已忽略: ' + src);
			}
		};
		if (this.option.logoCors) {
			img.crossOrigin = 'anonymous';
		}
		img.src = src;
	};

	Qrcode.prototype._applyLogo = function () {
		var opt = this.option;
		if (!opt.logo) {
			return;
		}
		if (this._logoState === 2 && this._logoImg) {
			paintLogo(this.canvas, this._logoImg, opt);
		} else if (this._logoState === 0) {
			this._loadLogo(String(opt.logo));
		}
	};

	Qrcode.prototype._build = function (text) {
		var opt = this.option;
		var content = text === undefined || text === null ? '' : String(text);
		// 先生成成功再替换 DOM, 更新失败时保留旧二维码
		var model = buildModel(content, opt.level);
		var canvas = createCanvas(model, opt);

		this.text = content;
		this.canvas = canvas;
		this.$elem.empty().append(canvas);
		this.$elem[0].style.setProperty('--pear-qrcode-size', opt.size + 'px');
		this._applyLogo();
	};

	function Qrcode(opt, $elem) {
		this.option = opt;
		this.$elem = $elem;
		this.canvas = null;
		this.text = '';
		this._logoImg = null;
		this._logoState = 0;
		this._logoToken = 0;
		this._destroyed = false;
		$elem.addClass('pear-qrcode');
		try {
			this._build(opt.text);
		} catch (err) {
			$elem.removeClass('pear-qrcode');
			throw err;
		}
	}

	/**
	 * 更新二维码内容
	 *
	 * @param text 新的二维码内容
	 * @returns 实例
	 */
	Qrcode.prototype.update = function (text) {
		if (this._destroyed) {
			return this;
		}
		this._build(text);
		return this;
	};

	// 获取当前 Canvas 元素
	Qrcode.prototype.getCanvas = function () {
		return this.canvas;
	};

	// 导出图片 DataURL (默认 PNG); logo 跨域污染画布时给出可读错误
	Qrcode.prototype.toDataURL = function (type, quality) {
		if (!this.canvas) {
			return '';
		}
		try {
			return this.canvas.toDataURL(type || 'image/png', quality);
		} catch (err) {
			throw new Error('qrcode: 无法导出图片（logo 跨域可能导致画布被污染，请改用同源或 base64 图片）');
		}
	};

	// 下载二维码图片 (默认 qrcode.png)
	Qrcode.prototype.download = function (filename) {
		var url = this.toDataURL('image/png');
		var link = document.createElement('a');
		link.href = url;
		link.download = filename || 'qrcode.png';
		link.style.display = 'none';
		document.body.appendChild(link);
		link.click();
		document.body.removeChild(link);
		return this;
	};

	// 销毁实例并清理容器
	Qrcode.prototype.destroy = function () {
		this._destroyed = true;
		this._logoToken += 1;
		this._logoImg = null;
		this.canvas = null;
		if (this.$elem && this.$elem.length) {
			this.$elem.removeData('pearQrcode').empty().removeClass('pear-qrcode');
			this.$elem[0].style.removeProperty('--pear-qrcode-size');
		}
		this.$elem = null;
	};

	/**
	 * 渲染二维码
	 *
	 * @param options 配置项, 详见 API.md qrcode 章节
	 * @returns 实例对象 (update/getCanvas/toDataURL/download/destroy)
	 */
	function render(options) {
		if (!core || typeof core !== 'function') {
			throw new Error('qrcode: 缺少 qrcode-generator 内核, 请确认已加载 component/pear/module/extends/qrcode.js');
		}
		var opt = normalize($.extend({}, DEFAULTS, options || {}));
		if (!opt.elem) {
			throw new Error('qrcode: 缺少容器 elem');
		}
		var $elem = $(opt.elem);
		if (!$elem.length) {
			throw new Error('qrcode: 未找到容器 ' + opt.elem);
		}
		// 同一容器重复渲染时先销毁旧实例
		var prev = $elem.data('pearQrcode');
		if (prev && typeof prev.destroy === 'function') {
			prev.destroy();
		}
		var instance = new Qrcode(opt, $elem);
		$elem.data('pearQrcode', instance);
		return instance;
	}

	// 销毁指定容器上的二维码实例
	function destroy(elem) {
		var $elem = $(elem);
		var prev = $elem.data('pearQrcode');
		if (prev && typeof prev.destroy === 'function') {
			prev.destroy();
		}
	}

	var qrcode = {
		render: render,
		destroy: destroy
	};

	exports(MOD_NAME, qrcode);
});
