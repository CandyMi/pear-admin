layui.define(['jquery', 'element'],
    function (exports) {

        var $ = layui.jquery;
        var tools = new function () {

            /**
             * @since 防抖算法 
             * 
             * @param fn 要执行的方法
             * @param time 防抖时间参数
             */
            this.debounce = function (fn, time) {
                var timer = null
                return function () {
                    var arguments = arguments[0]
                    if (timer) {
                        clearTimeout(timer)
                    }
                    timer = setTimeout(function () {
                        fn(arguments)
                    }, time)
                }
            }

            // image 转 base64
            this.imageToBase64 = function (img) {
                var canvas = document.createElement("canvas");
                canvas.width = img.width;
                canvas.height = img.height;
                var ctx = canvas.getContext("2d");
                ctx.drawImage(img, 0, 0, img.width, img.height);
                var ext = img.src.substring(img.src.lastIndexOf(".") + 1).toLowerCase();
                var dataURL = canvas.toDataURL("image/" + ext);
                return dataURL;
            }

            /**
             * 格式化后端 UTC 时间为本地时间字符串 (YYYY-MM-DD HH:mm:ss)
             * @param value 后端返回的时间字符串 (UTC, 形如 2026-12-20 08:00:00.000)
             * @param fallback 空值时的占位文本, 默认 '-'
             */
            this.formatDateTime = function (value, fallback) {
                if (value === undefined || value === null || value === '') {
                    return fallback === undefined ? '-' : fallback;
                }
                var text = String(value);
                var iso = text.replace(' ', 'T');
                if (!/(Z|[+-]\d{2}:?\d{2})$/.test(iso)) {
                    iso += 'Z';
                }
                var d = new Date(iso);
                if (isNaN(d.getTime())) {
                    return text;
                }
                var pad = function (n) {
                    return n < 10 ? '0' + n : '' + n;
                };
                return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) +
                    ' ' + pad(d.getHours()) + ':' + pad(d.getMinutes()) + ':' + pad(d.getSeconds());
            }
        };

        exports('tools', tools);
    })
