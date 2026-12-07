import Foundation

enum InjectedScript {
    /// Heartbeat + runtime config refresh expression sent periodically by CDPBridge while connected.
    static func heartbeatExpression(suppressEmptyMenu: Bool) -> String {
        let flag = suppressEmptyMenu ? "true" : "false"
        return "window.__agyFileMenuBridgeAlive = true; window.__agyFileMenuBridgeHeartbeat = Date.now(); window.__agyFileMenuSuppressEmpty = \(flag);"
    }

    /// Immediate config sync expression when user toggles the menu bar switch.
    static func setSuppressEmptyExpression(_ enabled: Bool) -> String {
        "window.__agyFileMenuSuppressEmpty = \(enabled ? "true" : "false");"
    }

    /// Cleanup expression sent before closing a CDP session or quitting the companion app.
    static let teardownExpression = #"""
(() => {
  window.__agyFileMenuBridgeAlive = false;
  window.__agyFileMenuBridgeHeartbeat = 0;
  window.__agyFileMenuSuppressEmpty = false;
  if (window.__agyFileMenuListener) {
    document.removeEventListener('contextmenu', window.__agyFileMenuListener, true);
    document.removeEventListener('contextmenu', window.__agyFileMenuListener, false);
    window.__agyFileMenuListener = null;
  }
  window.__agyFileMenuInstalledVersion = 0;
})();
"""#

    /// Idempotent DOM hook injected into Antigravity's main Hub page via CDP.
    /// 1. Local file/directory pills: capture-phase listener with pill-level official menu yield,
    ///    heartbeat liveness gate, excluded-region filter, and cross-pill text selection guard.
    /// 2. Optional blank-area dead-menu suppression: suppresses Antigravity's root fallback
    ///    disabled-only "Copy" menu when clicking empty/non-interactive areas with no text selection.
    static func source(suppressEmptyMenu: Bool) -> String {
        let initialSuppress = suppressEmptyMenu ? "true" : "false"
        return #"""
(() => {
  const HOOK_VERSION = 6;
  const HEARTBEAT_TTL_MS = 15000;
  const QUERY_TIMEOUT_MS = 800;
  const EXCLUDED_SELECTOR = [
    'aside',
    'nav',
    '[role="menu"]',
    '[role="menubar"]',
    '[role="dialog"]',
    '[role="alertdialog"]',
    '[data-testid="conversation-list-sidebar"]',
    '[data-testid="bottom-terminal-panel"]',
    '[data-testid="context-menu-popup"]',
    '[data-testid="context-menu-submenu-popup"]',
    'input',
    'textarea',
    '[contenteditable="true"]',
    '[contenteditable=""]',
    '[contenteditable="plaintext-only"]'
  ].join(', ');
  const INTERACTIVE_ALLOW_SELECTOR = 'input, textarea, [contenteditable="true"], [contenteditable=""], [contenteditable="plaintext-only"], a[href], img, video, audio';

  window.__agyFileMenuBridgeAlive = true;
  window.__agyFileMenuBridgeHeartbeat = Date.now();
  window.__agyFileMenuSuppressEmpty = __INITIAL_SUPPRESS__;

  if (window.__agyFileMenuInstalledVersion === HOOK_VERSION) {
    return 'already-installed';
  }
  window.__agyFileMenuInstalledVersion = HOOK_VERSION;

  const pendingQueries = new Map();
  let nextRequestId = 1;

  window.__agyFileMenuResolve = (requestId, payload) => {
    const entry = pendingQueries.get(requestId);
    if (!entry) return;
    pendingQueries.delete(requestId);
    clearTimeout(entry.timer);
    window.__agyFileMenuBridgeAlive = true;
    window.__agyFileMenuBridgeHeartbeat = Date.now();
    entry.resolve(payload);
  };

  function isBridgeHealthy() {
    if (window.__agyFileMenuBridgeAlive !== true) return false;
    if (typeof window.__agyFileMenuBridge !== 'function') return false;
    const hb = Number(window.__agyFileMenuBridgeHeartbeat || 0);
    return hb > 0 && (Date.now() - hb) < HEARTBEAT_TTL_MS;
  }

  function sendBridge(message) {
    if (typeof window.__agyFileMenuBridge !== 'function') {
      return false;
    }
    try {
      window.__agyFileMenuBridge(JSON.stringify(message));
      return true;
    } catch (_) {
      window.__agyFileMenuBridgeAlive = false;
      return false;
    }
  }

  function queryMenu(uri) {
    return new Promise((resolve) => {
      const id = nextRequestId++;
      const timer = setTimeout(() => {
        pendingQueries.delete(id);
        window.__agyFileMenuBridgeAlive = false;
        resolve(null);
      }, QUERY_TIMEOUT_MS);
      pendingQueries.set(id, { resolve, timer });
      if (!sendBridge({ id, type: 'queryMenu', uri })) {
        clearTimeout(timer);
        pendingQueries.delete(id);
        resolve(null);
      }
    });
  }

  function isLocalFileURI(uri) {
    if (typeof uri !== 'string') return false;
    const trimmed = uri.trim();
    if (!/^file:\/\//i.test(trimmed)) return false;
    const rest = trimmed.slice(7);
    return rest.startsWith('/') || /^localhost\//i.test(rest);
  }

  function isInExcludedRegion(el) {
    if (!el) return false;
    if (el.isContentEditable) return true;
    return Boolean(typeof el.closest === 'function' && el.closest(EXCLUDED_SELECTOR));
  }

  function hasNonEmptySelection() {
    if (typeof window.getSelection !== 'function') return false;
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed) return false;
    const text = typeof sel.toString === 'function' ? sel.toString().trim() : '';
    return text.length > 0;
  }

  function hasSelectionOutsideElement(el) {
    if (typeof window.getSelection !== 'function') return false;
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed) return false;
    const text = typeof sel.toString === 'function' ? sel.toString().trim() : '';
    if (!text) return false;
    const anchorInside = sel.anchorNode ? el.contains(sel.anchorNode) : false;
    const focusInside = sel.focusNode ? el.contains(sel.focusNode) : false;
    return !(anchorInside && focusInside);
  }

  function hasReactContextMenuHandler(node) {
    if (!node || typeof node !== 'object') return false;
    const keys = Object.keys(node);
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      if (k.startsWith('__reactProps$')) {
        const props = node[k];
        if (props && (typeof props.onContextMenu === 'function' || typeof props.onContextMenuCapture === 'function')) {
          return true;
        }
      }
    }
    return false;
  }

  function hasOwnPillContextMenu(el) {
    if (hasReactContextMenuHandler(el)) return true;
    const parent = el && el.parentElement;
    if (parent && typeof parent.tagName === 'string') {
      const tag = parent.tagName.toLowerCase();
      if ((tag === 'bdi' || tag === 'span') && hasReactContextMenuHandler(parent)) {
        return true;
      }
    }
    return false;
  }

  function isRootFallbackContainer(node) {
    if (!node || typeof node !== 'object') return false;
    const cl = node.classList;
    const hasFullClasses = Boolean(cl && typeof cl.contains === 'function' && cl.contains('h-full') && cl.contains('w-full'));
    if (!hasFullClasses) return false;
    const vw = Number(window.innerWidth || 0);
    const vh = Number(window.innerHeight || 0);
    if (vw <= 0 || vh <= 0) return true;
    return Number(node.clientWidth || 0) >= vw * 0.8 && Number(node.clientHeight || 0) >= vh * 0.8;
  }

  function shouldSuppressEmptyContextMenu(target) {
    if (window.__agyFileMenuSuppressEmpty !== true) return false;
    if (hasNonEmptySelection()) return false;

    const startEl = target instanceof Element
      ? target
      : (target && target.parentElement ? target.parentElement : null);
    if (!startEl) return false;

    // Never suppress inside excluded regions (sidebar, terminal, dialogs, popups) or editable/interactive elements.
    if (isInExcludedRegion(startEl)) {
      return false;
    }
    if (typeof startEl.closest === 'function' && startEl.closest(INTERACTIVE_ALLOW_SELECTOR)) {
      return false;
    }

    // Collect React context-menu handlers from target up to document.body.
    // If any component-specific handler exists (other than the single full-viewport root fallback), allow it.
    const handlers = [];
    let cur = startEl;
    while (cur && cur !== document.documentElement) {
      if (hasReactContextMenuHandler(cur)) {
        handlers.push(cur);
        if (handlers.length >= 2) {
          return false;
        }
      }
      cur = cur.parentElement;
    }

    if (handlers.length === 0) {
      return true;
    }
    return isRootFallbackContainer(handlers[0]);
  }

  function findEligibleLocalFileTarget(target) {
    const startEl = target instanceof Element
      ? target
      : (target && target.parentElement ? target.parentElement : null);
    if (!startEl) return null;
    if (isInExcludedRegion(startEl)) return null;

    const el = startEl.closest(
      '[data-uri^="file://" i], a[href^="file://" i]'
    );
    if (!el || isInExcludedRegion(el)) return null;
    if (hasOwnPillContextMenu(el)) return null;
    if (hasSelectionOutsideElement(el)) return null;

    const dataUri = el.getAttribute('data-uri');
    if (isLocalFileURI(dataUri)) {
      return { el, uri: dataUri.trim() };
    }

    const href = el.getAttribute('href');
    if (isLocalFileURI(href)) {
      return { el, uri: href.trim() };
    }

    return null;
  }

  function onContextMenu(event) {
    if (event.defaultPrevented) return;
    if (!isBridgeHealthy()) return;

    const match = findEligibleLocalFileTarget(event.target);
    if (!match) {
      if (shouldSuppressEmptyContextMenu(event.target)) {
        event.preventDefault();
        event.stopPropagation();
      }
      return;
    }

    const showContextMenu = window.electronNative && typeof window.electronNative.showContextMenu === 'function'
      ? window.electronNative.showContextMenu
      : null;
    if (!showContextMenu) return;

    event.preventDefault();
    event.stopPropagation();

    void (async () => {
      try {
        const menuInfo = await queryMenu(match.uri);
        if (!menuInfo || !Array.isArray(menuInfo.items) || menuInfo.items.length === 0) {
          return;
        }

        const selectedId = await showContextMenu(menuInfo.items);
        if (!selectedId) return;

        if (selectedId.startsWith('open-with:')) {
          const appPath = menuInfo.openWithMap && menuInfo.openWithMap[selectedId];
          if (appPath) {
            sendBridge({ type: 'action', action: 'open-with', path: menuInfo.path, appPath });
          }
          return;
        }

        sendBridge({ type: 'action', action: selectedId, path: menuInfo.path, uri: match.uri });
      } catch (_) {
        // Swallow UI dismissal errors without breaking page interaction.
      }
    })();
  }

  if (window.__agyFileMenuListener) {
    document.removeEventListener('contextmenu', window.__agyFileMenuListener, true);
    document.removeEventListener('contextmenu', window.__agyFileMenuListener, false);
  }
  window.__agyFileMenuListener = onContextMenu;
  document.addEventListener('contextmenu', onContextMenu, true);

  return 'installed-v6';
})();
"""#.replacingOccurrences(of: "__INITIAL_SUPPRESS__", with: initialSuppress)
    }
}
