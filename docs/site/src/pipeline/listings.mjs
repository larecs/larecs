// Numbered, captioned, linkable code listings and tables for guide pages.
//
// A container directive around one code block or one table numbers it in
// document order and renders its label as a caption below the content:
//
//   :::listing[The `move` kernel]{#lst-move}
//   {{< example file="particles/movement.mojo" region="kernel" >}}
//   :::
//
//   :::table[Filter steps]{#tbl-filter-steps}
//   | Step | Matches |
//   | --- | --- |
//   :::
//
// The label is Markdown and optional; without it the caption is just
// "Listing N" or "Table N". The id is optional too, and only needed to link to
// the block: a link with empty text, `[](#lst-move)`, becomes "Listing N".
// Listings and tables count separately and share one id namespace per page.
// A directive holding anything other than one block of its kind, a duplicate
// id, or an empty link to an unknown id fails the build.

const KINDS = {
  listing: { label: 'Listing', content: 'code', noun: 'code block', className: 'numbered listing' },
  table: { label: 'Table', content: 'table', noun: 'table', className: 'numbered numbered-table' },
};
const ID = /^[A-Za-z][\w-]*$/;

function* walk(node) {
  yield node;
  for (const child of node.children ?? []) yield* walk(child);
}

const where = (ctx, node) => `${ctx.fileURL?.pathname ?? 'page'}:${node.position?.start.line ?? '?'}`;
const key = (node) => node.position.start.offset;
const isSourceLink = (node) => node.type === 'paragraph' && node.children.length === 1 && node.children[0].type === 'link';
const isLabel = (node) => node.type === 'paragraph' && node.data?.directiveLabel;
const element = (tagName, properties, children) => ({ type: 'paragraph', data: { hName: tagName, hProperties: properties }, children });

/** Sätteri mdast plugin that numbers `:::listing` and `:::table` blocks. */
export const listings = {
  name: 'larecs-listings',
  options: { position: true },
  before(root, ctx) {
    const labels = new Map(); // id -> "Listing N" or "Table N"
    const blocks = new Map(); // source offset of a directive -> its number and id
    const counts = { listing: 0, table: 0 };
    for (const node of walk(root)) {
      if (node.type !== 'containerDirective' || !Object.hasOwn(KINDS, node.name)) continue;
      const kind = KINDS[node.name];
      const { id, ...extra } = node.attributes ?? {};
      if (Object.keys(extra).length) throw new Error(`:::${node.name} takes only an #id at ${where(ctx, node)}`);
      if (id !== undefined && !ID.test(id)) throw new Error(`:::${node.name} id needs a letter followed by letters, digits, _ or - at ${where(ctx, node)}`);
      const content = node.children.filter((child) => !isLabel(child));
      // A complete program renders as a <details> block around its source link
      // and fence, so a listing may hold raw HTML and that link besides its fence.
      const others = content.filter((child) => child.type !== kind.content && !(node.name === 'listing' && (child.type === 'html' || isSourceLink(child))));
      if (content.filter((child) => child.type === kind.content).length !== 1 || others.length)
        throw new Error(`:::${node.name} holds exactly one ${kind.noun} at ${where(ctx, node)}`);
      const number = ++counts[node.name];
      if (id !== undefined) {
        if (labels.has(id)) throw new Error(`Duplicate listing or table id "${id}" at ${where(ctx, node)}`);
        labels.set(id, `${kind.label} ${number}`);
      }
      blocks.set(key(node), { number, id });
    }
    ctx.data.labels = labels;
    ctx.data.blocks = blocks;
  },
  containerDirective(node, ctx) {
    if (!Object.hasOwn(KINDS, node.name)) return;
    const kind = KINDS[node.name];
    const { number, id } = ctx.data.blocks.get(key(node));
    const label = node.children.find(isLabel)?.children ?? [];
    const text = `${kind.label} ${number}`;
    const caption = [{ type: 'strong', children: [{ type: 'text', value: label.length ? `${text}.` : text }] }];
    if (label.length) caption.push({ type: 'text', value: ' ' }, ...label);
    const properties = { class: kind.className };
    if (id !== undefined) properties.id = id;
    return element('figure', properties, [...node.children.filter((child) => !isLabel(child)), element('figcaption', {}, caption)]);
  },
  link(node, ctx) {
    if (node.children.length !== 0 || !node.url.startsWith('#')) return;
    const text = ctx.data.labels.get(node.url.slice(1));
    if (!text) throw new Error(`Link to unknown listing or table "${node.url}" at ${where(ctx, node)}`);
    ctx.setProperty(node, 'children', [{ type: 'text', value: text }]);
  },
};
