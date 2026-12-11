import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';
import { larecsDocumentation } from './src/pipeline/integration.mjs';
import { satteri } from '@astrojs/markdown-satteri';
import { listings } from './src/pipeline/listings.mjs';
const deployment = new URL(process.env.DOCS_BASE_URL || 'https://larecs.github.io/larecs/dev/');
// The sidebar renders a marked first entry as its group's linked label.
const overview = (slug) => ({ slug, attrs: { 'data-group-overview': '' } });
export default defineConfig({
  site: deployment.origin,
  base: deployment.pathname,
  trailingSlash: 'always',
  outDir: './public',
  publicDir: './static',
  // Numbered listings and tables; see src/pipeline/listings.mjs.
  markdown: { processor: satteri({ mdastPlugins: [listings] }), shikiConfig: { langs: [], defaultColor: 'light' } },
  integrations: [starlight({
    title: 'Larecs',
    logo: { light: '../../branding/final/larecs-lockup.svg', dark: '../../branding/final/larecs-lockup-dark.svg', alt: 'Larecs', replacesTitle: true },
    // The integration copies these icons from branding/final/ into the site root.
    favicon: '/favicon.svg',
    head: [
      { tag: 'link', attrs: { rel: 'icon', href: `${deployment.pathname}favicon.ico`, sizes: '32x32' } },
      { tag: 'link', attrs: { rel: 'apple-touch-icon', href: `${deployment.pathname}apple-touch-icon.png` } },
    ],
    disable404Route: true,
    description: 'An Entity Component System for Mojo',
    social: [{ icon: 'github', label: 'GitHub', href: 'https://github.com/larecs/larecs' }],
    components: { SiteTitle: './src/components/SiteTitle.astro', Banner: './src/components/Banner.astro', PageSidebar: './src/components/PageSidebar.astro', Sidebar: './src/components/Sidebar.astro' },
    customCss: ['./src/styles/brand.css', './src/styles/api.css'],
    sidebar: [
      { label: 'Start', items: [overview('start'), { autogenerate: { directory: 'start' } }] },
      { label: 'Guides', items: [
        overview('guide'), 'guide/data_model', 'guide/systems_kernels',
        'guide/single_entity', 'guide/structural_changes', 'guide/shared_resources',
        'guide/execution_backends', 'guide/spatial_locality', 'guide/development_workflow',
      ] },
      { label: 'API', items: [overview('larecs'), { autogenerate: { directory: 'larecs', collapsed: true } }] },
    ],
  }), larecsDocumentation()],
});
