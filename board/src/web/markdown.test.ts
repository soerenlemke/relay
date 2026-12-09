// The spec view must never run or render markup from a spec.
import { describe, expect, it } from 'vitest';
import { renderMarkdown } from './markdown.ts';

describe('renderMarkdown', () => {
  it('shows a <script> in the spec text as text', () => {
    const html = renderMarkdown('# Title\n\n<script>alert(1)</script>\n\nText with <img src=x onerror=alert(1)>.');
    expect(html).not.toMatch(/<script/i);
    expect(html).not.toMatch(/<img/i);
    expect(html).toContain('&lt;script&gt;alert(1)&lt;/script&gt;');
  });

  it('refuses javascript: links and keeps Markdown', () => {
    const html = renderMarkdown('[x](javascript:alert(1)) and **bold** and `code`');
    expect(html).not.toMatch(/href="javascript/i);
    expect(html).toContain('<strong>bold</strong>');
    expect(html).toContain('<code>code</code>');
  });
});
