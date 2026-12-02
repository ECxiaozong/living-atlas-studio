function textNode(text) {
  return { nodeType: 3, textContent: String(text) };
}

export class Element extends EventTarget {
  constructor(tag) {
    super();
    this.tag = tag;
    this.nodeType = 1;
    this.childNodes = [];
    this.attributes = new Map();
    this.style = {};
    this.value = '';
  }
  get children() { return this.childNodes.filter(node => node.nodeType === 1); }
  get textContent() { return this.childNodes.map(node => node.textContent).join(''); }
  set textContent(value) { this.replaceChildren(...(value === '' ? [] : [String(value)])); }
  append(...nodes) {
    for (const child of nodes) {
      if (child.nodeType === 11) {
        this.append(...child.childNodes.splice(0));
      } else {
        const node = typeof child === 'string' ? textNode(child) : child;
        node.parent = this;
        this.childNodes.push(node);
      }
    }
  }
  replaceChildren(...nodes) { this.childNodes = []; this.append(...nodes); }
  remove() { this.parent.childNodes = this.parent.childNodes.filter(node => node !== this); }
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

export function makeDocument(ElementClass = Element) {
  return Object.assign(new ElementClass('document'), {
    body: new ElementClass('body'),
    createElement: tag => new ElementClass(tag),
    createTextNode: textNode,
    createDocumentFragment: () => Object.assign(new ElementClass('#document-fragment'), { nodeType: 11 }),
  });
}

export function setup() {
  globalThis.document = makeDocument();
  globalThis.window = Object.assign(new EventTarget(), { innerWidth: 320, innerHeight: 530 });
}
