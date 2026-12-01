window.atlasWheelBounds = (root, naturalHeight, selector) => {
  const page = document.scrollingElement;
  const layout = {
    above: !naturalHeight && page.scrollTop > 1,
    below: !naturalHeight && page.scrollTop + page.clientHeight < page.scrollHeight - 1,
    horizontal: []
  };
  for (const item of root.querySelectorAll(selector)) {
    if (item.scrollWidth <= item.clientWidth + 1) continue;
    const r = item.getBoundingClientRect();
    if (r.bottom >= 0 && r.top <= innerHeight) {
      layout.horizontal.push([r.x, r.y, r.width, r.height, Number(item.scrollLeft > 1),
        Number(item.scrollLeft + item.clientWidth < item.scrollWidth - 1)]);
    }
  }
  return layout;
};
