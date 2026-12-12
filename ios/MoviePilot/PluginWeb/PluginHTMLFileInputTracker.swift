import Foundation

/// 文件输入激活追踪器；原生明确 busy 时阻止选择，文件内容仍由浏览器管理。
enum PluginHTMLFileInputTracker {
  /// 供 documentStart、page world、所有 frame 注入的脚本；物理关闭由原生 ACK 决定。
  static let source: String = #"""
    (() => {
      'use strict';
      if (Object.prototype.hasOwnProperty.call(window, '__mpHTMLFileInputTracker')) return;
      const marker = '__MP_HTML_FILE_PANEL_V1__';
      const prompt = window.prompt;
      const apply = Reflect.apply;
      const getAttribute = Element.prototype.getAttribute;
      const hasAttribute = Element.prototype.hasAttribute;
      const matches = Element.prototype.matches;
      const records = new Map();
      const inputs = new WeakMap();
      const observedRoots = new WeakSet();
      const shadowRoots = new WeakMap();
      const observedTargets = new WeakSet();
      const observedEvents = new WeakSet();
      const activations = [];
      const tasks = [];
      const channel = new MessageChannel();

      // MessageChannel 只等待当前事件完成 dispatch，不用超时推断系统窗口已经关闭。
      channel.port1.onmessage = () => {
        const batch = tasks.splice(0);
        for (const task of batch) {
          try { task(); } catch (_) { /* 观察失败不得改变网页事件或原方法异常。 */ }
        }
      };
      function afterDispatch(task) {
        tasks.push(task);
        channel.port2.postMessage(null);
      }

      // 同步 prompt 只申请/撤销未 attach 的 reservation；不携带文件内容或凭据。
      function nativeRequest(payload) {
        try {
          const raw = apply(prompt, window, [marker, JSON.stringify(payload)]);
          const value = JSON.parse(raw);
          return value && typeof value === 'object' ? value : null;
        } catch (_) { return null; }
      }

      // 每次都从同一个真实节点读取当前属性，不猜 activeElement，也不替换原 input。
      function describe(input) {
        if (!(input instanceof HTMLInputElement) || input.type !== 'file') return null;
        return {
          accept: apply(getAttribute, input, ['accept']) || '',
          capture: apply(getAttribute, input, ['capture']),
          multiple: apply(hasAttribute, input, ['multiple']),
          directory: apply(hasAttribute, input, ['webkitdirectory']) || apply(hasAttribute, input, ['directory'])
        };
      }

      // 只有原生已确认 release/close 的回调能清理有效映射；此操作自身不解锁原生租约。
      function finish(nonce) {
        if (typeof nonce !== 'string') return false;
        const record = records.get(nonce);
        if (!record) return false;
        records.delete(nonce);
        if (inputs.get(record.input) === record) inputs.delete(record.input);
        record.pending.clear();
        return true;
      }

      function context(nonce) {
        if (typeof nonce !== 'string') return null;
        const record = records.get(nonce);
        if (!record) return null;
        try {
          const value = describe(record.input);
          return value ? { nonce, ...value } : null;
        } catch (_) { return null; }
      }

      // 只释放明确未发生默认激活的 reservation，attached panel 会由原生拒绝此释放。
      function releaseBlocked(record) {
        if (!record || records.get(record.nonce) !== record || record.openPossible || record.pending.size) return;
        const reply = nativeRequest({ action: 'release', nonce: record.nonce });
        if (reply && reply.status === 'released') finish(record.nonce);
      }

      // 区分原生明确 busy 与未接管；unsupported、脚本异常或空回复继续保留浏览器行为。
      function reserve(input) {
        try {
          const value = describe(input);
          if (!value || apply(matches, input, [':disabled'])) return { status: 'untracked', record: null };
          const old = inputs.get(input);
          if (old && records.get(old.nonce) === old) return { status: 'reserved', record: old };
          observeRoot(input.getRootNode());
          const reply = nativeRequest({ action: 'acquire', ...value });
          if (reply && reply.status === 'busy') return { status: 'busy', record: null };
          if (!reply || reply.status !== 'reserved' || typeof reply.nonce !== 'string' || !reply.nonce || records.has(reply.nonce)) return { status: 'untracked', record: null };
          const record = { nonce: reply.nonce, input, pending: new Set(), openPossible: false };
          records.set(record.nonce, record);
          inputs.set(input, record);
          return { status: 'reserved', record };
        } catch (_) { return { status: 'untracked', record: null }; }
      }

      // 同一方法激活中的 capture 监听复用申请结果，避免 busy 重复提示或嵌套节点冒用旧预占。
      function activationAttempt(input) {
        for (let index = activations.length - 1; index >= 0; index--) {
          if (activations[index].input === input) return activations[index].attempt;
        }
        return null;
      }

      // 只判断明确不能默认启动的状态；节点脱离 document 的浏览器差异不据此释放。
      function canActivate(input) {
        try { return describe(input) !== null && !apply(matches, input, [':disabled']); }
        catch (_) { return true; }
      }

      // label 的交互子元素不会激活其关联 input，避免为普通按钮预占文件租约。
      function activationInput(node) {
        if (node instanceof HTMLInputElement && node.type === 'file') return node;
        if (node instanceof HTMLLabelElement) {
          const control = node.control;
          return control instanceof HTMLInputElement && control.type === 'file' ? control : null;
        }
        return null;
      }

      function eventInput(event) {
        const path = typeof event.composedPath === 'function' ? event.composedPath() : [event.target];
        let interactive = false;
        for (const node of path) {
          if (!(node instanceof Element)) continue;
          if (node instanceof HTMLInputElement && node.type === 'file') return node;
          if (node instanceof HTMLLabelElement) return interactive ? null : activationInput(node);
          if (apply(matches, node, ['a[href],button,select,textarea,input,audio[controls],video[controls],details,embed,iframe,img[usemap]'])) interactive = true;
        }
        return null;
      }

      function observeClick(event) {
        try {
          if (observedEvents.has(event)) return;
          const input = eventInput(event);
          if (!input) return;
          observedEvents.add(event);
          // 更早监听取消时不新建预占，但原方法已预占的节点仍需等待 dispatch 后释放。
          const attempt = activationAttempt(input) || (event.defaultPrevented
            ? { status: 'untracked', record: inputs.get(input) }
            : reserve(input));
          if (attempt.status === 'busy') {
            event.preventDefault();
            return;
          }
          const record = attempt.record;
          if (!record) return;
          const targetsInput = event.composedPath().includes(input);
          record.pending.add(event);
          afterDispatch(() => {
            if (records.get(record.nonce) !== record) return;
            record.pending.delete(event);
            // label 本身只会转发 input click，不能把它当作系统窗口已可能打开。
            if (targetsInput && !event.defaultPrevented && canActivate(record.input)) record.openPossible = true;
            releaseBlocked(record);
          });
        } catch (_) { /* 除明确 busy 外，观察失败继续保留浏览器行为。 */ }
      }

      // 追踪现有/新增 open shadow root，以及 documentStart 后 attachShadow 创建的 closed root。
      function discover(root) {
        if (!root || typeof root.querySelectorAll !== 'function') return;
        if (root instanceof Element && root.shadowRoot) observeRoot(root.shadowRoot);
        for (const node of root.querySelectorAll('*')) if (node.shadowRoot) observeRoot(node.shadowRoot);
      }

      // 移除 iframe 所在的容器或 shadow host 也会结束其 browsing context，不能只看节点自身类型。
      function containsFrame(node) {
        const pending = [node];
        while (pending.length) {
          const current = pending.pop();
          if (current instanceof HTMLIFrameElement) return true;
          if (current instanceof Element) {
            const shadow = current.shadowRoot || shadowRoots.get(current);
            if (shadow) pending.push(shadow);
          }
          if (current && current.childNodes) for (const child of current.childNodes) pending.push(child);
        }
        return false;
      }

      // DOM 事件没有关闭 ACK 权限，只要求原生针对保存的 owner frame/nonce 复核存活。
      function probeFrameOwner(event) {
        try {
          if (!event || event.target instanceof HTMLIFrameElement) nativeRequest({ action: 'probe' });
        } catch (_) { /* 生命周期观察失败不能干扰网页事件。 */ }
      }

      function observeRoot(root) {
        if (!root || observedRoots.has(root) || typeof root.addEventListener !== 'function') return;
        observedRoots.add(root);
        if (root instanceof ShadowRoot) shadowRoots.set(root.host, root);
        root.addEventListener('click', observeClick, true);
        root.addEventListener('load', probeFrameOwner, true);
        const observer = new MutationObserver(changes => {
          let frameRemoved = false;
          for (const change of changes) {
            for (const node of change.addedNodes) {
              try { discover(node); } catch (_) { /* 观察失败不影响节点插入。 */ }
            }
            for (const node of change.removedNodes) {
              try { if (containsFrame(node)) frameRemoved = true; } catch (_) { /* 不改写 DOM 结果。 */ }
            }
          }
          if (frameRemoved) probeFrameOwner();
        });
        observer.observe(root, { childList: true, subtree: true });
        discover(root);
      }

      // 明确 busy 的 showPicker 不启动选择；其余调用保留原返回值、品牌校验与异常。
      function wrapActivation(prototype, name, opensWithoutClick) {
        const descriptor = Object.getOwnPropertyDescriptor(prototype, name);
        if (!descriptor || typeof descriptor.value !== 'function') return;
        const original = descriptor.value;
        Object.defineProperty(prototype, name, {
          ...descriptor,
          value: function (...args) {
            let activation = null;
            try {
              const input = opensWithoutClick
                ? (this instanceof HTMLInputElement && this.type === 'file' ? this : null)
                : activationInput(this);
              const attempt = reserve(input);
              activation = { input, attempt };
              if (opensWithoutClick && attempt.status === 'busy') return undefined;
              // 脱离 document 的程序化 click 仍可能派发事件，不能只依赖文档监听。
              if (input && !observedTargets.has(this)) {
                this.addEventListener('click', observeClick, true);
                observedTargets.add(this);
              }
            } catch (_) { /* 保留原方法的品牌校验。 */ }
            if (activation) activations.push(activation);
            try {
              const result = apply(original, this, args);
              if (activation && activation.attempt.record && opensWithoutClick) {
                const record = activation.attempt.record;
                if (canActivate(record.input)) record.openPossible = true;
                releaseBlocked(record);
              }
              return result;
            } catch (error) {
              try { releaseBlocked(activation && activation.attempt.record); } catch (_) { /* 原异常必须原样抛出。 */ }
              throw error;
            } finally {
              if (activation) activations.pop();
            }
          }
        });
      }

      Object.defineProperty(window, '__mpHTMLFileInputTracker', {
        value: Object.freeze({ context, finish }), configurable: false, writable: false
      });
      window.addEventListener('click', observeClick, true);
      observeRoot(document);
      wrapActivation(HTMLElement.prototype, 'click', false);
      wrapActivation(HTMLInputElement.prototype, 'showPicker', true);
      const shadowDescriptor = Object.getOwnPropertyDescriptor(Element.prototype, 'attachShadow');
      if (shadowDescriptor && typeof shadowDescriptor.value === 'function') {
        const attachShadow = shadowDescriptor.value;
        Object.defineProperty(Element.prototype, 'attachShadow', {
          ...shadowDescriptor,
          value: function (...args) {
            const root = apply(attachShadow, this, args);
            try { observeRoot(root); } catch (_) { /* 原方法返回的真实 ShadowRoot 保持不变。 */ }
            return root;
          }
        });
      }
      // change/cancel 只说明 DOM 结果，不能证明物理窗口关闭；等待 native finish(nonce)。
    })();
    """#
}
