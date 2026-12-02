export class Element extends EventTarget {
  constructor(tag) {
    super();
    this.tag = tag;
    this.children = [];
    this.attributes = new Map();
    this.style = {};
    this.value = '';
  }
  append(...nodes) {
    for (const node of nodes) { node.parent = this; this.children.push(node); }
  }
  replaceChildren(...nodes) { this.children = []; this.append(...nodes); }
  remove() { this.parent.children = this.parent.children.filter(node => node !== this); }
  closest(tag) { return this.tag === tag ? this : this.parent?.closest(tag); }
  setAttribute(name, value) { this.attributes.set(name, String(value)); }
  removeAttribute(name) { this.attributes.delete(name); }
  getAttribute(name) { return this.attributes.get(name); }
  getBoundingClientRect() { return { top: 80, bottom: 180, left: 185 }; }
  get offsetWidth() { return Math.min(286, parseFloat(this.style.maxWidth) || 286); }
  get offsetHeight() { return 124; }
  setSelectionRange(a, b) { this.selectionStart = a; this.selectionEnd = b; }
  focus() { document.activeElement = this; this.fire('focus'); }
  fire(name, fields = {}) {
    const event = Object.assign(new Event(name, { cancelable: true }), fields);
    this.dispatchEvent(event);
    return event;
  }
  requestSubmit() { this.fire('submit'); }
  descendants(className) {
    return this.children.flatMap(child => [
      ...(child.className?.split(' ').includes(className) ? [child] : []), ...child.descendants(className),
    ]);
  }
}

export function setup() {
  globalThis.document = { body: new Element('body'), createElement: tag => new Element(tag) };
  globalThis.window = Object.assign(new EventTarget(), { innerWidth: 320, innerHeight: 530 });
}
