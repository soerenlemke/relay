// Spec text to HTML for the spec view. Raw HTML in the text is not allowed
// (markdown-it with html: false escapes it), so a spec cannot bring its own
// script or markup; markdown-it also refuses javascript: and similar links.
import MarkdownIt from 'markdown-it';

const md = new MarkdownIt({ html: false, linkify: false, typographer: false });

export function renderMarkdown(text: string): string {
  return md.render(text);
}
