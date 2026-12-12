// Adapted from https://github.com/citrolabs/ego-lite/blob/aa6659cf86bb3e0e16625baa1d5785bbad0e38f5/package/ego-browser/src/driver/action-target.ts
// Copyright (c) 2026 CitroLabs. MIT license in ./LICENSE.
export const ACTION_POINT = `
  function actionPointForElement(target) {
    const view = target?.ownerDocument?.defaultView;
    if (!view) return null;
    const rects = Array.from(target.getClientRects?.() || []).filter(
      (rect) => rect.width > 0 && rect.height > 0
    );
    if (rects.length === 0) {
      const rect = target.getBoundingClientRect?.();
      if (!rect || rect.width <= 0 || rect.height <= 0) return null;
      rects.push(rect);
    }
    let best = null;
    for (const rect of rects) {
      const left = Math.max(0, rect.left);
      const top = Math.max(0, rect.top);
      const right = Math.min(view.innerWidth, rect.right);
      const bottom = Math.min(view.innerHeight, rect.bottom);
      const visibleArea = Math.max(0, right - left) * Math.max(0, bottom - top);
      const centerX = (rect.left + rect.right) / 2;
      const centerY = (rect.top + rect.bottom) / 2;
      const distanceX = centerX - Math.max(0, Math.min(view.innerWidth, centerX));
      const distanceY = centerY - Math.max(0, Math.min(view.innerHeight, centerY));
      const viewportDistance = distanceX * distanceX + distanceY * distanceY;
      if (
        !best ||
        visibleArea > best.visibleArea ||
        (visibleArea === best.visibleArea && viewportDistance < best.viewportDistance)
      ) {
        best = { rect, left, top, right, bottom, visibleArea, viewportDistance };
      }
    }
    if (best.visibleArea > 0) {
      return {
        x: (best.left + best.right) / 2,
        y: (best.top + best.bottom) / 2,
      };
    }
    return {
      x: (best.rect.left + best.rect.right) / 2,
      y: (best.rect.top + best.rect.bottom) / 2,
    };
  }
`
