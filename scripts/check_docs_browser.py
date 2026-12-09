"""Check rendered documentation in Chromium without a server or external requests."""

import json
import mimetypes
import re
from urllib.parse import unquote, urljoin, urlsplit

from playwright.sync_api import sync_playwright

from check_docs import ROOT, Site


VERSION_FIXTURE = {"default": "v9.9.9/", "versions": [
    {"id": "dev", "label": "Development", "path": "dev/"},
    {"id": "v9.9.9", "label": "v9.9.9", "path": "v9.9.9/", "latest": True},
    {"id": "v0.4.0", "label": "v0.4.0", "url": "https://github.com/larecs/larecs/tree/v0.4.0"},
]}


def deployment_root(base):
    """Return the Pages root path shared by every documentation version."""
    path = urlsplit(base).path
    return re.sub(r"(?:dev|v\d+\.\d+\.\d+(?:(?:a|b|rc)\d+)?|pr-preview/pr-\d+)/$", "", path)


def check_browser(public=None, base=None):
    """Exercise narrow layouts, real search results, declarations, SVGs and aliases."""
    site = Site(public=public, base=base)
    output = ROOT / "output/docs/browser"
    output.mkdir(parents=True, exist_ok=True)
    errors = []
    checked = []
    version_root = deployment_root(site.base)

    def local(route):
        url = urlsplit(route.request.url)
        origin = urlsplit(site.base)
        if url.netloc == origin.netloc and url.path == version_root + "versions.json":
            route.fulfill(json=VERSION_FIXTURE)
            return
        if url.netloc == origin.netloc and url.path.startswith(version_root + "v9.9.9/"):
            found = url.path in (version_root + "v9.9.9/", version_root + "v9.9.9/guide/")
            route.fulfill(status=200 if found else 404, content_type="text/html", body="<!doctype html><title>Release</title>")
            return
        if url.netloc != origin.netloc or not url.path.startswith(origin.path):
            errors.append(f"Unexpected external request: {url.geturl()}")
            route.abort()
            return
        path = site.public / unquote(url.path[len(origin.path):])
        if not path.suffix:
            path /= "index.html"
        if not path.is_file():
            errors.append(f"Missing browser resource: {url.path}")
            route.fulfill(status=404, body="Not found")
            return
        route.fulfill(body=path.read_bytes(), content_type=mimetypes.guess_type(path)[0] or "application/octet-stream")

    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        page = browser.new_page(viewport={"width": 360, "height": 900}, device_scale_factor=1)
        page.route("**/*", local)
        page.on("pageerror", lambda error: errors.append(str(error)))
        page.on("console", lambda message: errors.append(message.text)
                if message.type in {"error", "warning"} else None)
        for width in (360, 768, 1440):
            page.set_viewport_size({"width": width, "height": 900})
            for route in ("start/first_simulation/", "guide/execution_backends/",
                          "larecs/system/WorldAccessor/", "larecs/resource_adapter/ResourceAdapter/",
                          "guide/spatial_locality/", "guide/development_workflow/"):
                page.goto(urljoin(site.base, route), wait_until="networkidle")
                page.locator("main").wait_for()
                page.locator("details").evaluate_all("items => items.forEach(item => item.open = true)")
                page.evaluate("document.fonts.ready")
                overflow = page.evaluate("document.documentElement.scrollWidth > innerWidth + 1")
                if overflow:
                    raise ValueError(f"Page overflows {width}px viewport: {route}")
                if route.startswith("larecs/"):
                    declarations = page.locator(".api-declaration pre")
                    if not declarations.count():
                        raise ValueError(f"Missing API declarations: {route}")
                    for declaration in declarations.all():
                        if declaration.evaluate("node => getComputedStyle(node).whiteSpace !== 'pre-wrap' || node.scrollWidth > node.clientWidth + 1"):
                            raise ValueError(f"API declaration does not wrap at {width}px: {route}")
                    if route == "larecs/system/WorldAccessor/":
                        signature = declarations.filter(has_text="def run[").first.inner_text()
                        if 'def run[\n    filter: Filter,\n' not in signature or '](\n    mut self,\n    *bindings: *Bindings.values\n)' not in signature:
                            raise ValueError(f"API parameter and argument lines are not preserved: {route}")
                for image in page.locator("main img").all():
                    image.scroll_into_view_if_needed()
                    page.wait_for_function("image => image.complete && image.naturalWidth > 0", arg=image.element_handle())
                    try:
                        image.evaluate("image => image.decode()")
                    except Exception as error:
                        raise ValueError(f"Cannot decode {image.get_attribute('src')}: {errors}") from error
                    if image.get_attribute('src').endswith('.svg'):
                        if image.evaluate("image => image.getBoundingClientRect().width < 720 || !image.closest('.diagram') || getComputedStyle(image.closest('.diagram')).overflowX !== 'auto'"):
                            raise ValueError(f"Diagram labels shrink or cannot scroll at {width}px: {route}")
                checked.append({"route": route, "width": width})
                if width == 360 and route in {"start/first_simulation/", "larecs/system/WorldAccessor/"}:
                    page.screenshot(path=str(output / (route.strip("/").replace("/", "-") + ".png")), full_page=True)

        print("Browser: responsive layouts passed", flush=True)

        # Mobile navigation must expose both the primary route and the secondary links.
        page.set_viewport_size({"width": 360, "height": 900})
        page.goto(site.base, wait_until="networkidle")
        page.locator(".sl-menu-button").click()
        page.get_by_text("API", exact=True).first.wait_for(state="visible")
        page.get_by_role("link", name="Run kernels on threads and devices", exact=True).first.wait_for(state="visible")

        # Group labels navigate without toggling; only the caret collapses a group.
        page.set_viewport_size({"width": 1440, "height": 900})
        page.goto(urljoin(site.base, "start/"), wait_until="networkidle")
        for route in ("guide/", "larecs/world/"):
            href = urlsplit(urljoin(site.base, route)).path
            summary = page.locator(f'.sidebar-content summary:has(> a.group-link[href="{href}"])')
            if route == "guide/":
                summary.locator(".caret").click()
                if summary.evaluate("node => node.parentElement.open"):
                    raise ValueError(f"Sidebar caret does not collapse its group: {route}")
            summary.locator("a.group-link").click()
            page.wait_for_url(urljoin(site.base, route))
            if not page.locator(f'.sidebar-content summary:has(> a.group-link[href="{href}"])').evaluate(
                    "node => node.parentElement.open && node.querySelector('a').getAttribute('aria-current') === 'page'"):
                raise ValueError(f"Sidebar label does not open its group: {route}")
        page.evaluate("sessionStorage.clear()")

        page.set_viewport_size({"width": 1440, "height": 900})
        page.goto(urljoin(site.base, "guide/"), wait_until="networkidle")
        page.locator('button[data-open-modal]').click()
        search = page.locator('.pagefind-ui__search-input')
        search.fill("WorldAccessor")
        results = page.locator('.pagefind-ui__result-link')
        results.first.wait_for(state="visible")
        results.first.click()
        page.wait_for_load_state("networkidle")
        if not page.url.startswith(site.base):
            raise ValueError(f"Search escapes deployment prefix: {page.url}")
        if urlsplit(page.url).fragment:
            if not page.evaluate("Boolean(document.getElementById(decodeURIComponent(location.hash.slice(1))))"):
                raise ValueError(f"Search navigates to a missing heading: {page.url}")

        print("Browser: search navigation passed", flush=True)

        # Check fragment retention in both ordinary aliases and case-only type aliases.
        for old, current, fragment in (("guide/installation/", "start/installation/", "troubleshooting"),
                                       ("larecs/SystemContext/", "larecs/system/WorldAccessor/", "run-1"),
                                       ("larecs/EntitySelection/", "larecs/system/EntityBatch/", "run-1"),
                                       ("larecs/System/", "larecs/system/System/", "update")):
            page.goto(urljoin(site.base, old) + "#" + fragment, wait_until="networkidle")
            page.wait_for_url(urljoin(site.base, current) + "#" + fragment)
            if not page.evaluate("Boolean(document.getElementById(location.hash.slice(1)))"):
                raise ValueError(f"Redirect loses an incoming anchor: {old}#{fragment}")

        # The selector keeps the page in another version and falls back to its home.
        for route, expected in (("guide/", "v9.9.9/guide/"), ("guide/data_model/", "v9.9.9/")):
            page.goto(urljoin(site.base, route), wait_until="networkidle")
            page.get_by_role("button", name="Documentation version").click()
            menu = page.get_by_role("menu", name="Documentation versions")
            menu.get_by_role("menuitem", name="v0.4.0").wait_for()
            if [item.inner_text().split()[0] for item in menu.get_by_role("menuitem").all()][-3:] != ["Development", "v9.9.9", "v0.4.0"]:
                raise ValueError("Version selector omits manifest entries")
            if "Switch to v9.9.9" not in page.locator("[data-version-notice]").inner_text():
                raise ValueError("Unreleased docs do not point readers to the latest release")
            mark = len(errors)
            menu.get_by_role("menuitem", name="v9.9.9").click()
            page.wait_for_url(f"{urlsplit(site.base).scheme}://{urlsplit(site.base).netloc}{version_root}{expected}")
            del errors[mark:]  # The missing-page probe logs an expected 404.

        # Inspect the same fixed-palette SVG on a light canvas in both themes.
        page.goto(urljoin(site.base, "guide/execution_backends/"), wait_until="networkidle")
        for dark in (False, True):
            page.evaluate("dark => document.documentElement.dataset.theme = dark ? 'dark' : 'light'", dark)
            image = page.locator("main img").first
            image.scroll_into_view_if_needed()
            if image.evaluate("image => getComputedStyle(image).backgroundColor") != "rgb(255, 255, 255)":
                raise ValueError("SVG labels lose their light canvas in the dark theme")
            page.screenshot(path=str(output / ("figures-dark.png" if dark else "figures-light.png")))
        browser.close()
    if errors:
        raise ValueError("Browser failures: " + "; ".join(sorted(set(errors))))
    (output / "checks.json").write_text(json.dumps(checked, indent=2) + "\n")
    print(f"Verified {len(checked)} Chromium layouts, search, mobile navigation, redirects and figure canvases")


if __name__ == "__main__":
    check_browser()
