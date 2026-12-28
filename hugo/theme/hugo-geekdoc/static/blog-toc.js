// The list of headings beside a note (layouts/_default/single.html of
// modules/700-output/746-blog.el): marks the heading being read, keeps
// the mark in view in a long list, and on a narrow screen keeps the list
// closed until its button is pressed.
(() => {
  const toc = document.querySelector(".blog-toc");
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
    // scrollIntoView would move the page as well.
    const box = toc.getBoundingClientRect();
    const at = link.getBoundingClientRect();
    if (at.top < box.top || at.bottom > box.bottom) toc.scrollTop += at.top - box.top - box.height / 2;
  };

  toc.addEventListener("click", (event) => {
    if (narrow.matches && event.target.closest("a")) toc.open = false;
  });
  narrow.addEventListener("change", place);
  addEventListener("scroll", mark, { passive: true });
  place();
  mark();
})();
