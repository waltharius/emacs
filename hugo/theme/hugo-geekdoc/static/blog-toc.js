// The two lists beside a page, on the sites of modules/700-output/746-blog.el
// and 747-repo-docs.el (loaded by layouts/_partials/head/custom.html).

// The menu at the left scrolls by itself: it starts at the entry of the
// page being read, which may be far down.
(() => {
  const menu = document.querySelector(".gdoc-nav");
  const entry = menu?.querySelector("[aria-current], .is-active");
  if (!entry) return;
  const box = menu.getBoundingClientRect();
  const at = entry.getBoundingClientRect();
  if (at.bottom > box.bottom) menu.scrollTop += at.top - box.top - box.height / 2;
})();

// The headings at the right (_partials/blog-toc.html): marks the one being
// read, keeps the mark in view in a long list, and on a narrow screen keeps
// the list closed until its button is pressed.
(() => {
  const toc = document.querySelector(".blog-toc");
  if (!toc) return;
  const page = toc.parentElement;
  const narrow = matchMedia("(max-width: 75rem)");
  const links = [...toc.querySelectorAll("a")];
  const headings = links.map((a) => document.getElementById(decodeURIComponent(a.hash.slice(1))));
  let current = -1;

  // Geekdoc moves .gdoc-page with a transform when the menu of a phone
  // opens, and position: fixed does not hold inside a moved element: on a
  // narrow screen the list goes directly under body.
  const place = () => {
    toc.open = !narrow.matches;
    (narrow.matches ? document.body : page).append(toc);
  };

  const mark = () => {
    let i = headings.findLastIndex((h) => h && h.getBoundingClientRect().top < 120);
    // The last headings of a page may never reach its top.
    if (scrollY > 0 && innerHeight + scrollY >= document.documentElement.scrollHeight - 2) i = links.length - 1;
    if (i === current) return;
    links[current]?.classList.remove("is-current");
    current = i;
    const link = links[i];
    if (!link) return;
    link.classList.add("is-current");
    show(link);
  };

  // Brings an entry of the list into view; scrollIntoView would move the
  // page as well.
  const show = (link) => {
    const box = toc.getBoundingClientRect();
    const at = link.getBoundingClientRect();
    if (at.top < box.top || at.bottom > box.bottom) toc.scrollTop += at.top - box.top - box.height / 2;
  };

  toc.addEventListener("click", (event) => {
    if (narrow.matches && event.target.closest("a")) toc.open = false;
  });
  // Closed, the list has no size and cannot scroll: it catches up when it
  // opens.
  toc.addEventListener("toggle", () => {
    if (toc.open && links[current]) show(links[current]);
  });
  narrow.addEventListener("change", place);
  addEventListener("scroll", mark, { passive: true });
  place();
  mark();
})();
