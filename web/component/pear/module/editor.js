layui.define(['jquery', 'wangeditor'], function (exports) {
	"use strict";

	/**
	 * @since Pear Admin 4.0
	 *
	 * 富文本编辑器 (基于 wangEditor 5)
	 * 样式: component/pear/css/module/editor.css (已由 component/pear/css/pear.css 引入)
	 * 内核: component/pear/module/extends/wangeditor.js (UMD 发行版, 仅末尾追加 Layui 注册)
	 */
	var MOD_NAME = 'editor';
	var $ = layui.jquery;
	var wangEditor = layui.wangeditor;

	var uid = 0;

	// 默认图片上传: 本地图片转 base64 插入, 无后端也可用;
	// 需要接入文件上传接口时, 传 uploadImage: { server, fieldName, ... } 或 customUpload 函数
	var DEFAULT_IMAGE_UPLOAD = {
		allowedFileTypes: ['image/*'],
		maxFileSize: 2 * 1024 * 1024,
		customUpload: function (file, insertFn) {
			var reader = new FileReader();
			reader.onload = function () {
				insertFn(reader.result, file.name, '');
			};
			reader.readAsDataURL(file);
		}
	};

	// 将高度统一为 CSS 长度 (数字按 px)
	function toCssSize(value, fallback) {
		if (value === undefined || value === null || value === '') {
			return fallback;
		}
		return typeof value === 'number' || /^\d+$/.test(String(value)) ? value + 'px' : String(value);
	}

	// 图片上传配置: false 关闭; 函数作为 customUpload; 对象透传 wangEditor 的 uploadImage 配置
	function buildUploadConfig(uploadImage) {
		if (uploadImage === false) {
			return null;
		}
		if (typeof uploadImage === 'function') {
			return {
				allowedFileTypes: ['image/*'],
				maxFileSize: 2 * 1024 * 1024,
				customUpload: uploadImage
			};
		}
		if ($.isPlainObject(uploadImage)) {
			return $.extend({
				allowedFileTypes: ['image/*'],
				maxFileSize: 2 * 1024 * 1024
			}, uploadImage);
		}
		return $.extend({}, DEFAULT_IMAGE_UPLOAD);
	}

	/**
	 * 渲染富文本编辑器
	 *
	 * @param options 配置项, 详见 API.md editor 章节
	 * @returns 实例对象 (getHtml/getText/setHtml/clear/focus/blur/setReadonly/isReadonly/fullscreen/destroy/getEditor)
	 */
	function render(options) {
		if (!wangEditor || typeof wangEditor.createEditor !== 'function') {
			throw new Error('editor: 缺少 wangEditor 内核, 请确认已加载 component/pear/module/extends/wangeditor.js');
		}

		var opt = $.extend({
			elem: null,
			height: 300,
			value: null,
			placeholder: '请输入内容...',
			readonly: false,
			mode: 'default',
			toolbar: null,
			uploadImage: undefined,
			editorConfig: null,
			onChange: null,
			onCreated: null
		}, options || {});

		var $elem = $(opt.elem);
		if (!$elem.length) {
			throw new Error('editor: 未找到容器 ' + opt.elem);
		}

		// 同一容器重复渲染时先销毁旧实例, 避免内存泄漏
		var prev = $elem.data('pearEditor');
		if (prev && typeof prev.destroy === 'function') {
			prev.destroy();
		}

		uid += 1;
		var id = 'pear-editor-' + uid;
		var isTextarea = $elem.is('textarea');
		var $textarea = isTextarea ? $elem : null;
		var $host = null;
		var initialValue = opt.value;

		if (isTextarea) {
			// textarea 模式: 在原位置后插入编辑区并隐藏 textarea, 内容自动同步回 textarea
			$host = $('<div class="pear-editor"></div>');
			$textarea.after($host).hide();
			if (initialValue === null || initialValue === undefined) {
				initialValue = $textarea.val();
			}
		} else {
			$host = $elem.addClass('pear-editor').empty();
		}

		$host.attr('data-pear-editor', id);
		$host.css('--pear-editor-height', toCssSize(opt.height, '300px'));

		var $toolbar = $('<div class="pear-editor-toolbar" id="' + id + '-toolbar"></div>');
		var $content = $('<div class="pear-editor-content" id="' + id + '"></div>');
		if (opt.toolbar !== false) {
			$host.append($toolbar);
		}
		$host.append($content);

		var mode = opt.mode === 'simple' ? 'simple' : 'default';

		// 编辑器配置: 先合并透传配置, 再覆盖封装负责的字段
		var editorConfig = $.extend({}, opt.editorConfig || {});
		var userOnChange = editorConfig.onChange;
		var userOnCreated = editorConfig.onCreated;

		var menuConf = $.extend({}, editorConfig.MENU_CONF);
		if (opt.uploadImage !== undefined) {
			var uploadConf = buildUploadConfig(opt.uploadImage);
			if (uploadConf) {
				menuConf.uploadImage = uploadConf;
			}
		} else if (!menuConf.uploadImage) {
			menuConf.uploadImage = $.extend({}, DEFAULT_IMAGE_UPLOAD);
		}
		editorConfig.MENU_CONF = menuConf;
		editorConfig.placeholder = opt.placeholder;
		editorConfig.readOnly = !!opt.readonly;

		// 工具栏配置: 数组快捷作为 toolbarKeys; 对象透传 createToolbar 的 config
		var toolbarConfig = {};
		if ($.isArray(opt.toolbar)) {
			toolbarConfig.toolbarKeys = opt.toolbar;
		} else if ($.isPlainObject(opt.toolbar)) {
			toolbarConfig = $.extend({}, opt.toolbar);
		}
		if (opt.uploadImage === false) {
			toolbarConfig.excludeKeys = (toolbarConfig.excludeKeys || []).concat(['uploadImage']);
		}

		var destroyed = false;
		var rawEditor = null;
		var rawToolbar = null;

		var api = {
			// 获取 HTML
			getHtml: function () {
				return rawEditor ? rawEditor.getHtml() : '';
			},
			// 获取纯文本
			getText: function () {
				return rawEditor ? rawEditor.getText() : '';
			},
			// 设置 HTML 内容
			setHtml: function (html) {
				if (!rawEditor) {
					return api;
				}
				rawEditor.setHtml(html === null || html === undefined ? '' : String(html));
				if ($textarea) {
					$textarea.val(rawEditor.getHtml());
				}
				return api;
			},
			// 清空内容
			clear: function () {
				if (!rawEditor) {
					return api;
				}
				rawEditor.clear();
				if ($textarea) {
					$textarea.val(rawEditor.getHtml());
				}
				return api;
			},
			// 聚焦 / 失焦
			focus: function () {
				rawEditor && rawEditor.focus();
				return api;
			},
			blur: function () {
				rawEditor && rawEditor.blur();
				return api;
			},
			// 切换只读
			setReadonly: function (readonly) {
				if (!rawEditor) {
					return api;
				}
				if (readonly) {
					rawEditor.disable();
				} else {
					rawEditor.enable();
				}
				return api;
			},
			isReadonly: function () {
				return rawEditor ? rawEditor.isDisabled() : false;
			},
			// 切换全屏 (wangEditor 的 fullScreen 仅进入全屏, 关闭需调用 unFullScreen)
			fullscreen: function () {
				if (!rawEditor) {
					return api;
				}
				if (rawEditor.isFullScreen) {
					rawEditor.unFullScreen();
				} else {
					rawEditor.fullScreen();
				}
				return api;
			},
			// 销毁并还原容器 (textarea 模式会恢复 textarea)
			destroy: function () {
				if (destroyed) {
					return;
				}
				destroyed = true;
				var editorToDestroy = rawEditor;
				var toolbarToDestroy = rawToolbar;
				rawToolbar = null;
				rawEditor = null;
				if ($textarea) {
					$host.remove();
					$textarea.show().removeData('pearEditor');
				} else {
					$host.removeClass('pear-editor').removeAttr('data-pear-editor').empty().removeData('pearEditor');
				}
				// wangEditor 创建后的部分初始化在微任务中执行, 立即销毁会导致内部取不到编辑器实例;
				// 延迟到下一个宏任务再销毁原生实例, 避免出现未捕获的 Promise 异常
				setTimeout(function () {
					if (toolbarToDestroy && typeof toolbarToDestroy.destroy === 'function') {
						toolbarToDestroy.destroy();
					}
					if (editorToDestroy && typeof editorToDestroy.destroy === 'function') {
						editorToDestroy.destroy();
					}
				}, 0);
			},
			// 获取原始 wangEditor 实例 / 工具栏实例 (需要扩展能力时使用)
			getEditor: function () {
				return rawEditor;
			},
			getToolbar: function () {
				return rawToolbar;
			}
		};

		// 内容变化: 同步 textarea 并派发外部回调
		editorConfig.onChange = function (editor) {
			if (destroyed) {
				return;
			}
			var html = editor.getHtml();
			if ($textarea) {
				$textarea.val(html);
			}
			if (typeof opt.onChange === 'function') {
				opt.onChange(html, api);
			}
			if (typeof userOnChange === 'function') {
				userOnChange(editor);
			}
		};
		// 创建完成后由封装统一派发 onCreated, 避免在 toolbar 尚未创建时触发
		delete editorConfig.onCreated;

		rawEditor = wangEditor.createEditor({
			selector: '#' + id,
			html: initialValue === null || initialValue === undefined || initialValue === ''
				? '<p><br></p>'
				: String(initialValue),
			mode: mode,
			config: editorConfig
		});

		if (opt.toolbar !== false) {
			rawToolbar = wangEditor.createToolbar({
				editor: rawEditor,
				selector: '#' + id + '-toolbar',
				config: toolbarConfig,
				mode: mode
			});
		}

		if ($textarea) {
			$textarea.val(rawEditor.getHtml());
		}
		$elem.data('pearEditor', api);

		if (typeof opt.onCreated === 'function') {
			opt.onCreated(api);
		}
		if (typeof userOnCreated === 'function') {
			userOnCreated(rawEditor);
		}

		return api;
	}

	var editor = {
		/**
		 * 渲染富文本编辑器, 返回实例对象
		 */
		render: function (options) {
			return render(options);
		},
		/**
		 * 销毁指定容器 (或 textarea) 上的编辑器实例
		 */
		destroy: function (elem) {
			var instance = $(elem).data('pearEditor');
			if (instance && typeof instance.destroy === 'function') {
				instance.destroy();
			}
		}
	};

	exports(MOD_NAME, editor);
});
