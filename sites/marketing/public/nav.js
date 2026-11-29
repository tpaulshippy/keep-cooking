const toggle = document.querySelector('.nav-toggle');
const links = document.getElementById('nav-links');
const closeMenu = () => {
  links?.classList.remove('open');
  toggle?.setAttribute('aria-expanded', 'false');
};
toggle?.addEventListener('click', () => {
  const open = links.classList.toggle('open');
  toggle.setAttribute('aria-expanded', String(open));
});
// Collapse the mobile menu after following a link, on Escape, or on a tap outside the header.
links?.querySelectorAll('a').forEach((a) => a.addEventListener('click', closeMenu));
document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape') closeMenu();
});
document.addEventListener('click', (e) => {
  if (!e.target.closest('.site-header')) closeMenu();
});
