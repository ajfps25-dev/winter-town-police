// شارات الرتب. كل رتبة لها رسمة ذهبية تطلع بالكشف والملف وصفحة الرتب
const BADGE = (() => {
  const chev = (n, y) =>
    Array.from({ length: n }, (_, i) => `<path d="M8 ${y + i * 6}l12-8 12 8"/>`).join('');
  const rock = (n, y) =>
    Array.from({ length: n }, (_, i) => `<path d="M8 ${y + i * 6}q12 8 24 0"/>`).join('');
  const bars = (n) =>
    Array.from(
      { length: n },
      (_, i) =>
        `<rect x="${20 - (n * 8 - 3) / 2 + i * 8}" y="10" width="5" height="20" rx="1" fill="currentColor" stroke="none"/>`,
    ).join('');
  const star = (x, y, r) =>
    `<path fill="currentColor" stroke="none" d="M${Array.from({ length: 10 }, (_, i) => {
      const a = (Math.PI * i) / 5 - Math.PI / 2,
        k = i % 2 ? r * 0.42 : r;
      return (x + k * Math.cos(a)).toFixed(1) + ' ' + (y + k * Math.sin(a)).toFixed(1);
    }).join('L')}z"/>`;
  return {
    'LSPD Chief': star(12, 13, 6.5) + star(28, 13, 6.5) + star(12, 28, 6.5) + star(28, 28, 6.5),
    'Deputy LSPD Chief': star(20, 12, 6.5) + star(11, 27, 6.5) + star(29, 27, 6.5),
    General: star(11, 20, 7.5) + star(29, 20, 7.5),
    'Honorary Captain': star(20, 20, 11),
    Captain: bars(3),
    'Lieutenant II': bars(2),
    'Lieutenant I': bars(1),
    'Master Sergeant': chev(3, 13) + rock(2, 28),
    'Staff Sergeant': chev(3, 15) + rock(1, 31),
    Sergeant: chev(3, 18),
    'SWAT Operator': '<circle cx="20" cy="20" r="9"/><path d="M20 6v9M20 25v9M6 20h9M25 20h9"/>',
    'Senior Lead Officer': chev(2, 17) + star(20, 30, 5),
    'Senior Officer': chev(2, 17) + '<circle cx="20" cy="30" r="2.5" fill="currentColor" stroke="none"/>',
    'Officer Three': chev(2, 21),
    'Officer Two': chev(1, 24),
    'Officer One': '<path d="M20 8l10 4v8c0 6-4 10-10 12-6-2-10-6-10-12v-8z"/>',
    'Solo Cadet':
      '<circle cx="20" cy="20" r="9"/><circle cx="20" cy="20" r="3" fill="currentColor" stroke="none"/>',
    Cadet: '<circle cx="20" cy="20" r="9"/>',
  };
})();
function badgeOf(rank, big) {
  const s = document.createElement('span');
  s.className = 'bdg' + (big ? ' big' : '');
  s.setAttribute('aria-hidden', 'true');
  // الرسمات ثابتة من فوق، ما يدخل هنا أي نص من الكشف
  s.innerHTML = `<svg viewBox="0 0 40 40" fill="none" stroke="currentColor" stroke-width="3" stroke-linejoin="round" stroke-linecap="round">${BADGE[rank] || BADGE.Cadet}</svg>`;
  return s;
}
