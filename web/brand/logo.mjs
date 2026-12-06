// The arcmac logo as SVG: a glowing geometric "A" inside segmented rings on a dark tile.
// `p` prefixes the ids so the logo can appear more than once on a page.
export const arcmacLogo = (p = "am") => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" role="img" aria-label="arcmac">
<defs>
<linearGradient id="${p}t" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#1a1e29"/><stop offset="1" stop-color="#07080c"/></linearGradient>
<linearGradient id="${p}r" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#6fe7ff"/><stop offset="1" stop-color="#2b6cff"/></linearGradient>
<radialGradient id="${p}h" cx=".5" cy=".5" r=".5"><stop offset="0" stop-color="#2f8cff" stop-opacity=".35"/><stop offset="1" stop-color="#2f8cff" stop-opacity="0"/></radialGradient>
<filter id="${p}g" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="5" result="b"/><feMerge><feMergeNode in="b"/><feMergeNode in="SourceGraphic"/></feMerge></filter>
</defs>
<rect x="8" y="8" width="240" height="240" rx="56" fill="url(#${p}t)"/>
<rect x="8.5" y="8.5" width="239" height="239" rx="55.5" fill="none" stroke="#ffffff" stroke-opacity=".08"/>
<circle cx="128" cy="128" r="96" fill="url(#${p}h)"/>
<g fill="none" stroke="url(#${p}r)" stroke-linecap="round" filter="url(#${p}g)">
<circle cx="128" cy="128" r="86" stroke-width="9" stroke-dasharray="104 31" transform="rotate(-80 128 128)"/>
<circle cx="128" cy="128" r="66" stroke-width="5" stroke-dasharray="58 20 18 20" stroke-opacity=".8" transform="rotate(35 128 128)"/>
</g>
<g fill="none" stroke="#eef8ff" stroke-width="15" stroke-linecap="round" stroke-linejoin="round" filter="url(#${p}g)">
<path d="M98 168 L128 86 L158 168"/><path d="M109 140 H147"/>
</g>
</svg>`;
