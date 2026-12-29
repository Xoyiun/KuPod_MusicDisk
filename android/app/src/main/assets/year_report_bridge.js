// 注入酷狗年报页面最前面的桥接脚本：让页面在酷狗 App 之外运行，
// 并把年报数据接口改成同源地址，由原生层用本机存档应答。
(function () {
  var host = window.KuPodReport;

  window.external.superCall = function (cmd, json) {
    return host.superCall(String(cmd), json === undefined ? '' : String(json));
  };

  // 首次返回时页面会弹窗介绍在酷狗里怎么再找到年报，这里用不上；标成刚看过，直接返回。
  // 2026 年只看有没有标记，2025 年看标记的时间，满一天会再弹，所以每次打开都重写。
  localStorage.setItem('backDialog', String(Date.now()));

  // 页面按核心数与内存分三档画质，两项都到 8 才用最高档（分辨率与帧率上限最高）。
  ['hardwareConcurrency', 'deviceMemory'].forEach(function (name) {
    Object.defineProperty(navigator, name, { value: 8, configurable: true });
  });

  var open = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function (method, url) {
    var args = Array.prototype.slice.call(arguments);
    if (/\/v1\/user_year\/get_(youth_)?data/.test(String(url))) {
      args[1] = location.origin + '/__kupod/report';
    }
    return open.apply(this, args);
  };

  // App 不在前台时网页不能出声：停掉正在播的，期间要求播放的也先记下，回来再接着播。
  // 原本就没在播的（例如用户关了音乐）不会被记下。
  var waiting = [];
  var play = HTMLMediaElement.prototype.play;
  HTMLMediaElement.prototype.play = function () {
    if (host.isForeground()) return play.call(this);
    if (waiting.indexOf(this) < 0) waiting.push(this);
    return Promise.resolve();
  };
  window.__kupodForeground = function (foreground) {
    if (foreground) {
      waiting.splice(0).forEach(function (media) {
        media.play().catch(function () {});
      });
      return;
    }
    document.querySelectorAll('audio, video').forEach(function (media) {
      if (media.paused) return;
      waiting.push(media);
      media.pause();
    });
  };

  // 「收藏至我的歌单」要用酷狗的登录凭证，网页里没有；拦下点击，由 App 提示。
  window.addEventListener('click', function (event) {
    var button = event.target.closest && event.target.closest('.stopPageSwipe[class*="ollect"]');
    if (!button) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    host.collectSongs();
  }, true);

  // 当前页的标识（序号-页名-面）；加载页与翻页动画中返回空串。
  // 画面宽大于高时网页会把内容转 90 度，标识后面再加上「 rotated」。
  window.__kupodPage = function () {
    try {
      var root = document.querySelector('[class*="Container_wrap"]');
      var key = Object.keys(root).find(function (k) {
        return /^__react(InternalInstance|Fiber)/.test(k);
      });
      for (var fiber = root[key]; fiber; fiber = fiber.return) {
        var state = fiber.stateNode && fiber.stateNode.state;
        if (!state || !Array.isArray(state.pages)) continue;
        var page = state.pages[state.animateIndex];
        if (!page || page.name === 'loading' || window.animating) return '';
        var side = (state.readingCursorByPage || {})[page.name];
        var index = ('0' + state.animateIndex).slice(-2);
        var rotated = document.querySelector('[data-yrs-rotated="1"]');
        return index + '-' + page.name + (side ? '-' + side : '') + (rotated ? ' rotated' : '');
      }
    } catch (e) {}
    return '';
  };

  // 截图时隐去所有按钮（页面统一标了 stopPageSwipe）、向上箭头与滑动提示；只改透明度，不影响点击与排版。
  window.__kupodControls = function (visible) {
    var root = document.documentElement;
    if (!document.getElementById('kupod-shot')) {
      var style = document.createElement('style');
      style.id = 'kupod-shot';
      style.textContent = ['.stopPageSwipe', '[class*="UpIcon_wrap"]', '.yrs-swipe-hint']
        .map(function (target) { return '.kupod-shot ' + target; }).join(',') +
        '{opacity:0!important;transition:none!important}';
      document.head.appendChild(style);
    }
    root.classList.toggle('kupod-shot', !visible);
  };
})();
