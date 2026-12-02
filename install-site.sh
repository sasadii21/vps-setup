#!/usr/bin/env bash
# =============================================================================
#  install-site.sh  |  Movie & series download site with nginx, TLS 1.3,
#  HTTP/2, HTTP/3 and X25519MLKEM768
#  Version 9.6 (domain management: install, replace, remove, ACME email change;
#  non-interactive --auto mode; no proxy automation by design)
# =============================================================================
set -Eeuo pipefail

# Stylesheet version, appended as ?v= to the <link> in layout(). Bump this
# on EVERY change to assets/style.css: the nginx config serves /assets/ with
# "expires 30d", so without a new URL browsers keep the old stylesheet for a
# month and never see the new rules (this is what hid the posters in v9.2:
# fresh browsers saw them, returning visitors with a cached stylesheet did not).
CSS_VER=6

export PATH="/usr/local/bin:$PATH"

if [ -t 1 ]; then R=$'\e[31m'; G=$'\e[32m'; Y=$'\e[33m'; C=$'\e[36m'; N=$'\e[0m'; else R=""; G=""; Y=""; C=""; N=""; fi
info() { echo "${C}➜${N} $*"; }
ok()   { echo "${G}✔${N} $*"; }
warn() { echo "${Y}⚠${N}  $*"; }
die()  { echo "${R}✘ $*${N}" >&2; exit 1; }
trap 'echo "${R}✘ Unexpected error on line $LINENO: $BASH_COMMAND${N}" >&2' ERR
SCRIPT_SELF="$(readlink -f "$0")"

usage() {
cat <<'EOF'
Usage:
  sudo bash install-site.sh                              Interactive menu
  sudo bash install-site.sh [domain] [options]           Install the site
  sudo bash install-site.sh --auto -d example.com        Non-interactive install
  sudo bash install-site.sh --replace old.com new.com    Change domain
  sudo bash install-site.sh --remove old.com             Remove a domain completely
  sudo bash install-site.sh --update-email me@mail.com   Change ACME account email

Options:
  -d, --domain DOMAIN    Domain name (or as the first argument)
  -e, --email EMAIL      Email for the ACME account (optional)
  -l, --local PORT       nginx listens only on 127.0.0.1:PORT (when another
                         service owns port 443, e.g. a manually run proxy)
      --auto             Non-interactive mode: never prompt, never read stdin.
                         DNS mismatches and the OS-upgrade confirmation fail
                         instead of asking (use --force / --yes-upgrade-os).
      --ca NAME          letsencrypt (default) or google (Google Trust Services)
      --eab-kid ID       Key ID for EAB (only with --ca google)
      --eab-hmac KEY     HMAC key for EAB (only with --ca google)
      --no-nginx-repo    Do not install the official nginx.org nginx (HTTP/3)
      --no-build-openssl Do not compile OpenSSL 3.5 (even if the system lacks it)
      --upgrade-os       Upgrade the OS to the next LTS release
      --yes-upgrade-os   Auto-confirm the upgrade (for non-interactive runs)
      --staging          Staging certificate (no rate limits)
      --force            Continue despite warnings
      --overwrite-site   Rewrite the site files from scratch
      --no-firewall      Do not touch the firewall
      --no-dryrun        Skip the automatic-renewal test
      --remove           Remove a domain completely (nginx, certificate, site files)
      --replace OLD      Remove the old domain before installing the new one
      --update-email EMAIL  Change the ACME account email without reinstalling
  -h, --help             Show this help
EOF
}

# ============================ Site content ===================================
# NOTE: the generated site is a Persian movie/series download site. All
# posters are real poster art (TMDB / Wikipedia / poster sites), downloaded
# at install time into assets/posters/ and referenced from the stylesheet
# (same-origin, so they load everywhere). If a download fails, the rule falls
# back to the remote URL; with no image at all the gradient placeholder shows.
# Download buttons lead to per-title download
# pages that list qualities; quality pages show file details and the direct
# link as text only.

# Genres: slug|Persian name
GENRES=(
  "action|اکشن"
  "drama|درام"
  "comedy|کمدی"
  "horror|ترسناک"
  "scifi|علمی‌تخیلی"
  "animation|انیمیشن"
  "crime|جنایی"
  "adventure|ماجراجویی"
  "fantasy|فانتزی"
)

# Titles: slug|Persian title|English title|kind|year (display)|genre slug|
#         duration|rating|director|synopsis|quality|sort year (Gregorian)
TITLES=(
  "separation|جدایی نادر از سیمین|A Separation|movie|۱۳۹۰|drama|۱۲۳ دقیقه|8.3|اصغر فرهادی|زوجی در آستانه جدایی بر سر مهاجرت و نگهداری از پدر بیمار، درگیر ماجرایی می‌شوند که زندگی چند خانواده را به هم گره می‌زند.|BluRay 1080p|2011|https://www.dvdsreleasedates.com/posters/800/A/A-Separation-2011-movie-poster.jpg"
  "forushande|فروشنده|The Salesman|movie|۱۳۹۵|drama|۱۲۵ دقیقه|7.8|اصغر فرهادی|زوجی جوان پس از جابه‌جایی به خانه‌ای جدید، با حادثه‌ای روبه‌رو می‌شوند که رابطه‌شان را زیر و رو می‌کند.|BluRay 1080p|2016|https://www.cinemaclock.com/images/posters/1000x1500/64/the-salesman-2016-poster.jpg"
  "metri|متری شیش و نیم|Just 6.5|movie|۱۳۹۷|crime|۱۳۱ دقیقه|7.9|سعید روستایی|پلیس مبارزه با مواد مخدر در تعقیب یک قاچاقچی بزرگ است و در این مسیر با لایه‌های پنهان شهر روبه‌رو می‌شود.|BluRay 1080p|2018|https://image.tmdb.org/t/p/w500/ujNhy2Vu7S1FHuwePMIYMkIbGTj.jpg"
  "ghahreman|قهرمان|A Hero|movie|۱۴۰۰|drama|۱۲۷ دقیقه|7.5|اصغر فرهادی|مردی که برای مرخصی کوتاه از زندان بیرون آمده، با پیدا کردن یک کیف پول تصمیمی می‌گیرد که زندگی‌اش را عوض می‌کند.|BluRay 1080p|2021|https://upload.wikimedia.org/wikipedia/en/8/8d/A_Hero_Farhadi.jpg"
  "shawshank|رستگاری در شاوشنک|The Shawshank Redemption|movie|1994|drama|۱۴۲ دقیقه|9.3|فرانک دارابونت|بانکداری که به ناحق به زندان افتاده، در طول بیست سال با امید و صبر، راهی برای آزادی پیدا می‌کند.|BluRay 1080p|1994|https://image.tmdb.org/t/p/w500/9cqNxx0GxF0bflZmeSMuL5tnGzr.jpg"
  "inception|تلقین|Inception|movie|2010|scifi|۱۴۸ دقیقه|8.8|کریستوفر نولان|دزدی که به خواب دیگران نفوذ می‌کند، مأموریتی غیرممکن می‌گیرد: کاشتن یک ایده در ذهن یک نفر.|BluRay 1080p|2010|https://image.tmdb.org/t/p/w500/ljsZTbVsrQSqZgWeep2B1QiDKuh.jpg"
  "interstellar|میان‌ستاره‌ای|Interstellar|movie|2014|scifi|۱۶۹ دقیقه|8.7|کریستوفر نولان|گروهی از فضانوردان از یک کرم‌چاله می‌گذرند تا برای بشریت در حال نابودی، خانه‌ای تازه پیدا کنند.|BluRay 1080p|2014|https://image.tmdb.org/t/p/w500/gEU2QniE6E77NI6lCU6MxlNBvIx.jpg"
  "dark-knight|شوالیه تاریکی|The Dark Knight|movie|2008|action|۱۵۲ دقیقه|9.0|کریستوفر نولان|بتمن با جوکر روبه‌رو می‌شود؛ دشمنی که می‌خواهد گاتهام را به آشوب بکشد و قهرمان را به مرز شکست ببرد.|BluRay 1080p|2008|https://image.tmdb.org/t/p/w500/qJ2tW6WMUDux911r6m7haRef0WH.jpg"
  "parasite|انگل|Parasite|movie|2019|crime|۱۳۲ دقیقه|8.5|بونگ جون هو|خانواده‌ای فقیر با نقشه‌ای زیرکانه وارد زندگی خانواده‌ای ثروتمند می‌شوند؛ تا وقتی که رازی قدیمی همه‌چیز را به هم می‌ریزد.|BluRay 1080p|2019|https://image.tmdb.org/t/p/w500/7IiTTgloJzvGI1TAYymCfbfl3vT.jpg"
  "joker|جوکر|Joker|movie|2019|crime|۱۲۲ دقیقه|8.4|تاد فیلیپس|کمدینی شکست‌خورده در گاتهام، پس از سال‌ها تحقیر، آرام‌آرام به چهره‌ای بدل می‌شود که شهر را می‌لرزاند.|BluRay 1080p|2019|https://image.tmdb.org/t/p/w500/udDclJoHjfjb8Ekgsd4FDteOkCU.jpg"
  "breaking-bad|بریکینگ بد|Breaking Bad|series|2008|crime|۵ فصل|9.5|وینس گیلیگان|معلم شیمی که سرطان گرفته، برای تأمین آینده خانواده‌اش وارد دنیای ساخت مواد مخدر می‌شود و به قدرتمندترین چهره آن بدل می‌گردد.|WEB-DL 1080p|2008|https://image.tmdb.org/t/p/w500/anFx9aTOOYqgS3v7x3R84Kz67ly.jpg"
  "game-of-thrones|بازی تاج‌وتخت|Game of Thrones|series|2011|fantasy|۸ فصل|9.2|دیوید بنیاف و دی. بی. وایس|خاندان‌های بزرگ وستروس بر سر تخت آهنین می‌جنگند، در حالی که خطری باستانی از شمال نزدیک می‌شود.|WEB-DL 1080p|2011|https://image.tmdb.org/t/p/w500/1XS1oqL89opfnbLl8WnZY1O1uJx.jpg"
  "money-heist|خانه کاغذی|Money Heist|series|2017|crime|۵ فصل|8.2|آلکس پینا|گروهی سارق با نقشه‌ای دقیق به ضرابخانه سلطنتی اسپانیا حمله می‌کنند و بزرگ‌ترین سرقت تاریخ را رقم می‌زنند.|WEB-DL 1080p|2017|https://image.tmdb.org/t/p/w500/reEMJA1uzscCbkpeRJeTT2bjqUp.jpg"
  "last-of-us|آخرین بازمانده|The Last of Us|series|2023|horror|۲ فصل|8.8|کریگ مازن و نیل دراکمن|بیست سال پس از فروپاشی تمدن، مردی خشن باید دختری را که شاید کلید نجات بشریت است، از دل آمریکا عبور دهد.|WEB-DL 1080p|2023|https://image.tmdb.org/t/p/w500/dmo6TYuuJgaYinXBPjrgG9mB5od.jpg"
  "soul|روح|Soul|movie|2020|animation|۱۰۰ دقیقه|8.0|پیت داکتر|معلم موسیقی که زندگی‌اش را وقف جاز کرده، در آستانه بزرگ‌ترین اجرای عمرش حادثه‌ای برایش رخ می‌دهد و نگاهش به زندگی عوض می‌شود.|BluRay 1080p|2020|https://image.tmdb.org/t/p/w500/hm58Jw4Lw8OIeECIq5qyPYhAeRJ.jpg"
  "intouchables|دست‌نیافتنی‌ها|The Intouchables|movie|2011|comedy|۱۱۲ دقیقه|8.5|اولیویه ناکاش و اریک تولدانو|مرد ثروتمند و ویلچرنشینی، پرستاری از حاشیه شهر استخدام می‌کند و دوستی عجیبی میانشان شکل می‌گیرد.|BluRay 1080p|2011|https://upload.wikimedia.org/wikipedia/en/9/93/The_Intouchables.jpg"
  "dune|تلماسه|Dune|movie|2021|adventure|۱۵۵ دقیقه|8.0|دنی ویلنوو|پل آتریدس به سیاره بیابانی آراکیس می‌رود، جایی که سرنوشت او با گران‌بهاترین ماده کهکشان گره خورده است.|BluRay 1080p|2021|https://image.tmdb.org/t/p/w500/v1tRXZ4JtD2Iv6fjkPvT4GiwslV.jpg"
)

# Persian name of a genre slug.
genre_name() {
  local g slug name
  for g in "${GENRES[@]}"; do
    IFS='|' read -r slug name <<< "$g"
    if [ "$slug" = "$1" ]; then printf '%s' "$name"; return 0; fi
  done
  printf '%s' "$1"
}

# Poster gradient (two hex colours) for a genre slug.
genre_gradient() {
  case "$1" in
    action)    echo "#dc2626|#7f1d1d" ;;
    drama)     echo "#2563eb|#1e3a8a" ;;
    comedy)    echo "#d97706|#92400e" ;;
    horror)    echo "#4b5563|#000000" ;;
    scifi)     echo "#0891b2|#164e63" ;;
    animation) echo "#db2777|#831843" ;;
    crime)     echo "#57534e|#1c1917" ;;
    adventure) echo "#16a34a|#14532d" ;;
    fantasy)   echo "#7c3aed|#4c1d95" ;;
    *)         echo "#334155|#0f172a" ;;
  esac
}

# Print one title record (pipe-separated) for a slug.
title_record() {
  local t slug
  for t in "${TITLES[@]}"; do
    IFS='|' read -r slug _ <<< "$t"
    if [ "$slug" = "$1" ]; then printf '%s' "$t"; return 0; fi
  done
  # Not found: print nothing, still return 0 (callers test for empty output).
  # Returning 1 here would fire the ERR trap on an expected "not found" path.
  return 0
}

# Slugs sorted by sort-year (newest first), one per line.
titles_newest() {
  local t slug _ _ _ _ _ _ _ _ _ _ sy
  for t in "${TITLES[@]}"; do
    IFS='|' read -r slug _ _ _ _ _ _ _ _ _ _ sy _ <<< "$t"
    printf '%s|%s\n' "$sy" "$slug"
  done | sort -t'|' -k1,1nr | cut -d'|' -f2
}

# Slugs sorted by rating (highest first), one per line.
titles_popular() {
  local t slug _ _ _ _ _ _ rating _ _ _
  for t in "${TITLES[@]}"; do
    IFS='|' read -r slug _ _ _ _ _ _ rating _ _ _ <<< "$t"
    printf '%s|%s\n' "$rating" "$slug"
  done | sort -t'|' -k1,1nr | cut -d'|' -f2
}

# Poster art: the background lives in assets/style.css as a .poster-<slug>
# rule (written by write_site). It MUST NOT be an inline style attribute:
# the strict CSP (style-src 'self') blocks inline styles, so a background set
# inline never renders at all. The play icon is only drawn when a title has
# no poster URL. Args: slug fa-title en-title year genre-slug [large] [poster-url]
poster_html() {
  local cls="poster poster-$1"
  if [ "${6:-}" = "large" ]; then cls="$cls poster-lg"; fi
  if [ -n "${7:-}" ]; then
    printf '<span class="%s" role="img" aria-label="%s"></span>' \
      "$cls" "$2"
  else
    printf '<span class="%s"><svg viewBox="0 0 64 64" aria-hidden="true"><rect x="6" y="10" width="52" height="44" rx="6" fill="rgba(255,255,255,.14)"/><circle cx="32" cy="32" r="13" fill="rgba(255,255,255,.22)"/><path d="M28 24l14 8-14 8z" fill="#fff"/><rect x="12" y="16" width="6" height="6" rx="1" fill="rgba(255,255,255,.5)"/><rect x="12" y="42" width="6" height="6" rx="1" fill="rgba(255,255,255,.5)"/><rect x="46" y="16" width="6" height="6" rx="1" fill="rgba(255,255,255,.5)"/><rect x="46" y="42" width="6" height="6" rx="1" fill="rgba(255,255,255,.5)"/></svg></span>' \
      "$cls"
  fi
}

# One grid card for a title slug.
title_card() {
  local rec slug fa en kind year genre dur rating _ _ _
  rec=$(title_record "$1"); [ -n "$rec" ] || return 0
  IFS='|' read -r slug fa en kind year genre dur rating _ _ _ _ poster <<< "$rec"
  printf '<a class="card" href="/title/%s.html">%s<span class="card-body"><strong>%s</strong><small>%s · %s · ★ %s</small><span class="kind">%s</span></span></a>\n' \
    "$slug" "$(poster_html "$slug" "$fa" "$en" "$year" "$genre" "" "$poster")" "$fa" "$year" "$(genre_name "$genre")" "$rating" "$([ "$kind" = series ] && echo "سریال" || echo "فیلم")"
}

layout() {
  local rel="$1" title="$2" desc="$3" path="$4" noindex="${5:-0}" canon="" robots=""
  if [ "$path" != "-" ]; then canon="<link rel=\"canonical\" href=\"https://$DOMAIN$path\">"; fi
  if [ "$noindex" = 1 ]; then robots='<meta name="robots" content="noindex">'; fi
  mkdir -p "$(dirname "$SITE_ROOT/$rel")"
  {
    cat <<HEAD
<!DOCTYPE html>
<html lang="fa" dir="rtl">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$title</title>
<meta name="description" content="$desc">
$canon
$robots
<meta property="og:title" content="$title">
<meta property="og:description" content="$desc">
<meta property="og:type" content="website">
<meta property="og:locale" content="fa_IR">
<meta name="theme-color" content="#1f4d45">
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="alternate" type="application/rss+xml" title="$DOMAIN" href="/feed.xml">
<link rel="stylesheet" href="/assets/style.css?v=$CSS_VER">
</head>
<body>
<a class="skip" href="#main">رفتن به محتوا</a>
<header class="site-header"><div class="wrap bar">
  <a class="brand" href="/">$DOMAIN</a>
  <nav aria-label="منو"><a href="/">خانه</a><a href="/movies/">فیلم‌ها</a><a href="/series/">سریال‌ها</a><a href="/genres/">ژانرها</a><a href="/new/">جدیدترین‌ها</a><a href="/popular/">محبوب‌ترین‌ها</a><a href="/search/">جستجو</a><a href="/about">درباره</a></nav>
</div></header>
<main id="main" class="wrap">
HEAD
    cat
    cat <<TAIL
</main>
<footer class="site-footer"><div class="wrap foot">
  <span>© $(date +%Y) $DOMAIN — دانلود فیلم و سریال با دوبله و زیرنویس فارسی · منبع پوسترها: TMDB و ویکی‌پدیا</span>
  <span><a href="/about">درباره</a> · <a href="/contact">تماس</a> · <a href="/privacy">حریم خصوصی</a> · <a href="/security">امنیت</a> · <a href="/feed.xml">RSS</a> · <a href="/sitemap.xml">نقشه سایت</a> · <a href="/.well-known/security.txt">security.txt</a></span>
</div></footer>
</body>
</html>
TAIL
  } > "$SITE_ROOT/$rel"
}

feat() {
  local cls="ok" mk="✔" text="$3"
  if [ "$2" != 1 ]; then cls="no"; mk="—"; text="${4:-}"; fi
  printf '<li class="%s"><span class="mk" aria-hidden="true">%s</span><div><strong>%s</strong><small>%s</small></div></li>\n' "$cls" "$mk" "$1" "$text"
}

write_security() {
  layout security.html "امنیت و پروتکل‌ها | $DOMAIN" "وضعیت واقعی TLS، HTTP/2، HTTP/3 و گواهی این سایت." "/security" 0 <<EOF
<section class="page">
<h1>امنیت و پروتکل‌های این سایت</h1>
<p>این فهرست هنگام نصب و بر اساس تنظیمات واقعی سرور ساخته شده است. اگر قابلیتی روی سرور فعال نباشد، همان‌جا علامت خط می‌خورد و چیزی بیشتر از واقعیت ادعا نمی‌شود.</p>
<ul class="checks">
$(feat "TLS 1.3" 1 "فقط نسخه‌ی ۱٫۳ پذیرفته می‌شود و نسخه‌های قدیمی‌تر غیرفعال‌اند." "")
$(feat "HTTP/2" 1 "چند درخواست هم‌زمان روی یک اتصال، با ALPN برابر h2." "")
$(feat "X25519MLKEM768" "$PQ_OK" "تبادل کلید ترکیبی که در برابر حمله‌های کوانتومی آینده مقاوم است." "نیازمند OpenSSL نسخه‌ی ۳٫۵ یا بالاتر روی سرور.")
$(feat "HTTP/3 (QUIC)" "$H3_OK" "پروتکل سوم HTTP روی UDP، با اعلام از طریق هدر Alt-Svc." "نیازمند nginx نسخه‌ی ۱٫۲۵ به بالا که با ماژول http_v3 ساخته شده باشد.")
$(feat "OCSP stapling" "$OCSP_OK" "سرور پاسخ OCSP را همراه گواهی می‌فرستد تا مرورگر برای بررسی اعتبار گواهی به مرجع صدور مراجعه نکند." "در این نصب فعال نشد.")
$(feat "محدودیت نرخ" 1 "محدودیت منصفانه‌ی درخواست از هر آی‌پی، سایت را در برابر سیل درخواست محافظت می‌کند و خواننده‌ی عادی را اذیت نمی‌کند." "")
$(feat "گواهی معتبر" 1 "گواهی صادرشده توسط $CA_NAME با تمدید خودکار." "")
</ul>
<p>برای امنیت بیشتر، هدرهای HSTS، X-Content-Type-Options و X-Frame-Options هم فعال‌اند.</p>
</section>
EOF
}

# Detail page for one title.
write_title_page() {
  local rec slug fa en kind year genre dur rating director synopsis quality poster
  rec=$(title_record "$1"); [ -n "$rec" ] || return 0
  IFS='|' read -r slug fa en kind year genre dur rating director synopsis quality _ poster <<< "$rec"
  local kind_fa="فیلم"; [ "$kind" = series ] && kind_fa="سریال"
  local list_path="/movies/"; [ "$kind" = series ] && list_path="/series/"
  layout "title/$slug.html" "$fa | $DOMAIN" "$synopsis" "/title/$slug.html" 0 <<EOF
<article class="detail">
<p class="crumb"><a href="/">خانه</a> / <a href="$list_path">$kind_fa‌ها</a> / <a href="/genre/$genre/">$(genre_name "$genre")</a></p>
<div class="detail-top">
$(poster_html "$slug" "$fa" "$en" "$year" "$genre" large "$poster")
<div class="detail-info">
<h1>$fa</h1>
<p class="en-title">$en ($year)</p>
<ul class="meta">
<li><span>ژانر</span><a href="/genre/$genre/">$(genre_name "$genre")</a></li>
<li><span>سال انتشار</span>$year</li>
<li><span>مدت</span>$dur</li>
<li><span>امتیاز</span>★ $rating از ۱۰</li>
<li><span>کارگردان</span>$director</li>
<li><span>کیفیت</span>$quality</li>
<li><span>زبان</span>دوبله فارسی + زیرنویس فارسی</li>
</ul>
<p class="synopsis">$synopsis</p>
<div class="cta"><a class="btn" href="/title/$slug-download.html">دانلود $kind_fa</a><a class="btn ghost" href="/title/$slug-download.html">مشاهده کیفیت‌ها</a></div>
</div>
</div>
<section class="section">
<div class="sec-head"><h2>پیشنهادهای مشابه</h2></div>
<div class="cards">
$(related_cards "$slug" "$genre")
</div>
</section>
</article>
EOF
}

# Up to 5 other titles of the same genre (fill with popular titles if needed).
related_cards() {
  local self="$1" genre="$2" n=0 slug rec g
  for rec in "${TITLES[@]}"; do
    IFS='|' read -r slug _ _ _ _ g _ _ _ _ _ <<< "$rec"
    if [ "$slug" != "$self" ] && [ "$g" = "$genre" ]; then
      title_card "$slug"; n=$((n + 1))
      [ "$n" -ge 5 ] && return 0
    fi
  done
  if [ "$n" -lt 5 ]; then
    while IFS= read -r slug; do
      if [ "$slug" != "$self" ]; then
        rec=$(title_record "$slug"); [ -n "$rec" ] || continue
        IFS='|' read -r _ _ _ _ _ g _ _ _ _ _ <<< "$rec"
        [ "$g" = "$genre" ] && continue
        title_card "$slug"; n=$((n + 1))
        [ "$n" -ge 5 ] && break
      fi
    done < <(titles_popular)
  fi
}

# Download page for one title: quality list.
write_download_page() {
  local rec slug fa en kind year genre dur rating _ synopsis quality
  rec=$(title_record "$1"); [ -n "$rec" ] || return 0
  IFS='|' read -r slug fa en kind year genre dur rating _ synopsis quality _ <<< "$rec"
  local kind_fa="فیلم"; [ "$kind" = series ] && kind_fa="سریال"
  local size480 size720 size1080 unit
  if [ "$kind" = series ]; then size480="۳۰۰ مگابایت"; size720="۶۰۰ مگابایت"; size1080="۱٫۲ گیگابایت"; unit="هر قسمت";
  else size480="۷۰۰ مگابایت"; size720="۱٫۵ گیگابایت"; size1080="۳ گیگابایت"; unit=""; fi
  layout "title/$slug-download.html" "دانلود $fa | $DOMAIN" "دانلود $fa با کیفیت‌های 480p و 720p و 1080p، دوبله فارسی و زیرنویس فارسی." "/title/$slug-download.html" 0 <<EOF
<section class="page">
<p class="crumb"><a href="/">خانه</a> / <a href="/title/$slug.html">$fa</a></p>
<h1>دانلود $fa</h1>
<p class="lead-sm">$synopsis</p>
<table class="dl-table">
<thead><tr><th>کیفیت</th><th>فرمت</th><th>حجم $unit</th><th>زبان</th><th></th></tr></thead>
<tbody>
<tr><td><strong>480p</strong></td><td>$quality · x265</td><td>$size480</td><td>دوبله فارسی</td><td><a class="btn small" href="/title/$slug-480p.html">دانلود</a></td></tr>
<tr><td><strong>720p</strong></td><td>$quality · x265</td><td>$size720</td><td>دوبله فارسی + زیرنویس</td><td><a class="btn small" href="/title/$slug-720p.html">دانلود</a></td></tr>
<tr><td><strong>1080p</strong></td><td>$quality · x265</td><td>$size1080</td><td>دوبله فارسی + زیرنویس</td><td><a class="btn small" href="/title/$slug-1080p.html">دانلود</a></td></tr>
</tbody>
</table>
<p class="note">همه لینک‌ها مستقیم و قابل ادامه (resume) هستند. برای پخش، از پخش‌کننده‌ای استفاده کنید که زیرنویس فارسی را پشتیبانی کند.</p>
<p><a class="back" href="/title/$slug.html">← بازگشت به صفحه $fa</a></p>
</section>
EOF
}

# Per-quality page: file details + direct link shown as text (no media served).
write_quality_page() {
  local rec slug fa en kind year genre dur rating _ synopsis quality q size
  rec=$(title_record "$1"); [ -n "$rec" ] || return 0
  q="$2"
  IFS='|' read -r slug fa en kind year genre dur rating _ synopsis quality _ <<< "$rec"
  case "$q" in
    480p) if [ "$kind" = series ]; then size="۳۰۰ مگابایت (هر قسمت)"; else size="۷۰۰ مگابایت"; fi ;;
    720p) if [ "$kind" = series ]; then size="۶۰۰ مگابایت (هر قسمت)"; else size="۱٫۵ گیگابایت"; fi ;;
    *)    if [ "$kind" = series ]; then size="۱٫۲ گیگابایت (هر قسمت)"; else size="۳ گیگابایت"; fi ;;
  esac
  layout "title/$slug-$q.html" "دانلود $fa $q | $DOMAIN" "دانلود مستقیم $fa با کیفیت $q، $quality." "/title/$slug-$q.html" 0 <<EOF
<section class="page">
<p class="crumb"><a href="/">خانه</a> / <a href="/title/$slug.html">$fa</a> / <a href="/title/$slug-download.html">دانلود</a></p>
<h1>$fa — کیفیت $q</h1>
<table class="dl-table">
<tbody>
<tr><th>نام فایل</th><td><code>$slug-$q.mkv</code></td></tr>
<tr><th>کیفیت</th><td>$q · $quality · x265</td></tr>
<tr><th>حجم</th><td>$size</td></tr>
<tr><th>زبان</th><td>دوبله فارسی + زیرنویس فارسی چسبیده</td></tr>
<tr><th>سال</th><td>$year</td></tr>
</tbody>
</table>
<div class="link-box">
<p><strong>لینک مستقیم دانلود</strong></p>
<code>https://dl.$DOMAIN/files/$slug-$q.mkv</code>
<p class="note">لینک مستقیم است و دانلود را می‌توان ادامه داد. اگر دانلود شروع نشد، نشانی بالا را در مرورگر باز کنید.</p>
</div>
<p><a class="back" href="/title/$slug-download.html">← بازگشت به کیفیت‌های $fa</a></p>
</section>
EOF
}

# A list page (movies / series / genre / new / popular) with a grid of cards.
write_list_page() {
  local rel="$1" title="$2" desc="$3" path="$4" kind="$5" slugs="$6"
  local slug
  {
    echo "<section class=\"blog-head\"><h1>$title</h1><p class=\"lead\">$desc</p></section>"
    echo '<section class="section"><div class="cards">'
    for slug in $slugs; do title_card "$slug"; done
    echo '</div></section>'
  } > /tmp/list-body-$$.html
  layout "$rel" "$title | $DOMAIN" "$desc" "$path" 0 < /tmp/list-body-$$.html
  rm -f /tmp/list-body-$$.html
}

# Slugs of one kind (movie|series), one per line.
titles_of_kind() {
  local t slug _ _ kind
  for t in "${TITLES[@]}"; do
    IFS='|' read -r slug _ _ kind _ <<< "$t"
    [ "$kind" = "$1" ] && printf '%s\n' "$slug"
  done
  return 0
}

# Slugs of one genre, one per line.
titles_of_genre() {
  local t slug _ _ _ _ genre
  for t in "${TITLES[@]}"; do
    IFS='|' read -r slug _ _ _ _ genre _ <<< "$t"
    [ "$genre" = "$1" ] && printf '%s\n' "$slug"
  done
  return 0
}

write_site() {
  info "Building the site in $SITE_ROOT"
  mkdir -p "$SITE_ROOT"/{fonts,assets,title,genre,movies,series,genres,new,popular,search,.well-known}

  local font_url="https://cdn.jsdelivr.net/gh/rastikerdar/vazirmatn@v33.003/fonts/webfonts/Vazirmatn[wght].woff2"
  local font="$SITE_ROOT/fonts/vazirmatn.woff2"
  if ! curl -fsSgL --max-time 30 -o "$font" "$font_url" || [ "$(stat -c%s "$font" 2>/dev/null || echo 0)" -lt 10000 ]; then
    rm -f "$font"; warn "Font download failed; falling back to system fonts."
  fi

  cat > "$SITE_ROOT/assets/style.css" <<'CSS'
@font-face{font-family:"Vazirmatn";src:url(/fonts/vazirmatn.woff2) format("woff2");font-weight:100 900;font-display:swap}
:root{
  --bg:#faf8f3;--surface:#ffffff;--ink:#1b2622;--muted:#5d6a64;--line:#e6e2d6;
  --brand:#1f4d45;--brand-ink:#ffffff;--accent:#c8553d;--soft:#eef4f1;--ok:#1e9a58;
  --radius:16px;--shadow:0 1px 2px rgba(20,30,27,.06),0 8px 24px rgba(20,30,27,.06);
  color-scheme:light;
}
@media (prefers-color-scheme:dark){
  :root{--bg:#0e1614;--surface:#14201d;--ink:#e7eee9;--muted:#9bb0a7;--line:#23332e;--brand:#7fc7b5;--brand-ink:#0e1614;--accent:#f0866c;--soft:#172823;--ok:#4fd392;--shadow:0 1px 2px rgba(0,0,0,.4),0 8px 24px rgba(0,0,0,.35);color-scheme:dark}
}
*{box-sizing:border-box;margin:0;padding:0}
html{-webkit-text-size-adjust:100%}
body{font-family:"Vazirmatn",Tahoma,sans-serif;background:var(--bg);color:var(--ink);line-height:1.9;min-height:100vh;display:flex;flex-direction:column;-webkit-font-smoothing:antialiased}
a{color:inherit;text-decoration:none;transition:color .2s}
a:hover{color:var(--accent)}
:focus-visible{outline:2px solid var(--accent);outline-offset:3px;border-radius:4px}
.wrap{width:100%;max-width:1280px;margin-inline:auto;padding-inline:24px}
main{flex:1;padding-bottom:72px}
.skip{position:absolute;inset-inline-start:-999px;top:0}
.skip:focus{inset-inline-start:16px;top:12px;background:var(--surface);padding:8px 12px;border-radius:8px;z-index:9}
.site-header{position:sticky;top:0;z-index:5;background:color-mix(in srgb,var(--bg) 85%,transparent);backdrop-filter:blur(10px);-webkit-backdrop-filter:blur(10px);border-bottom:1px solid var(--line)}
.bar{display:flex;justify-content:space-between;align-items:center;gap:12px;flex-wrap:wrap;padding-block:14px}
.brand{font-weight:800;font-size:1.1rem;direction:ltr;display:inline-flex;align-items:center;gap:10px;justify-self:start}
.brand::before{content:"";width:12px;height:12px;border-radius:4px;background:var(--accent)}
nav{display:flex;gap:18px;font-size:.93rem;color:var(--muted);flex-wrap:wrap;flex:1;justify-content:center}
nav a:hover{color:var(--accent)}
.search-box{display:flex;gap:8px;margin-top:20px}
.search-box input{flex:1;padding:11px 16px;border:1px solid var(--line);border-radius:999px;background:var(--surface);color:var(--ink);font-family:inherit;font-size:1rem}
.search-box button{padding:11px 22px;border-radius:999px;border:0;background:var(--brand);color:var(--brand-ink);font-weight:700;font-family:inherit;cursor:pointer}
.hero{padding-block:56px 32px;text-align:center}
.eyebrow{display:inline-block;font-size:.85rem;color:var(--brand);background:var(--soft);border:1px solid var(--line);padding:2px 14px;border-radius:999px;margin-bottom:18px}
.hero h1{font-size:clamp(1.9rem,5vw,3rem);font-weight:800;line-height:1.5;max-width:22ch;margin-inline:auto}
.lead{margin-top:14px;color:var(--muted);max-width:60ch;font-size:1.05rem;margin-inline:auto}
.lead-sm{color:var(--muted);max-width:70ch}
.feature{display:grid;grid-template-columns:280px 1fr;align-items:center;gap:28px;background:var(--surface);border:1px solid var(--line);border-radius:var(--radius);padding:24px;box-shadow:var(--shadow);margin-top:28px}
.feature h2{font-size:1.4rem;font-weight:800;line-height:1.6}
.feature .en-title{color:var(--muted);direction:ltr;text-align:center}
.feature-info{text-align:center}.feature-info .lead-sm{margin-inline:auto}.feature-info .cta{justify-content:center}
.status{display:inline-flex;gap:10px;align-items:center;margin-top:16px;font-size:.9rem;color:var(--muted);direction:ltr}
.dot{width:8px;height:8px;border-radius:50%;background:var(--ok);box-shadow:0 0 0 4px color-mix(in srgb,var(--ok) 22%,transparent)}
.cta{display:flex;gap:12px;flex-wrap:wrap;margin-top:22px}
.btn{display:inline-flex;align-items:center;padding:11px 22px;border-radius:999px;background:var(--brand);color:var(--brand-ink);font-weight:700;font-size:.95rem}
.btn:hover{color:var(--brand-ink);filter:brightness(1.08)}
.btn.ghost{background:transparent;color:var(--ink);border:1px solid var(--line)}
.btn.ghost:hover{color:var(--accent);border-color:var(--accent)}
.btn.small{padding:7px 18px;font-size:.88rem}
.section{padding-block:36px}
.sec-head{display:flex;justify-content:space-between;align-items:baseline;margin-bottom:20px;gap:12px}
h2{font-size:1.3rem;font-weight:800}
.sec-head a{color:var(--muted);font-size:.95rem}
.chips{display:flex;gap:10px;flex-wrap:wrap;justify-content:center}
.chip{padding:6px 16px;border-radius:999px;border:1px solid var(--line);background:var(--surface);font-size:.9rem}
.chip:hover{border-color:var(--brand);color:var(--brand)}
.cards{display:grid;grid-template-columns:repeat(auto-fill,minmax(180px,1fr));gap:18px}
@media (min-width:1100px){.cards{grid-template-columns:repeat(auto-fill,minmax(210px,1fr))}}
@media (min-width:1000px){.bar{display:grid;grid-template-columns:1fr auto 1fr}}
.card{display:flex;flex-direction:column;background:var(--surface);border:1px solid var(--line);border-radius:var(--radius);overflow:hidden;box-shadow:var(--shadow);transition:transform .2s,border-color .2s}
.card:hover{transform:translateY(-3px);border-color:var(--brand);color:inherit}
.poster{position:relative;display:flex;flex-direction:column;justify-content:flex-end;align-items:flex-start;aspect-ratio:2/3;padding:14px;color:#fff;overflow:hidden}
.poster svg{position:absolute;top:50%;left:50%;width:64px;height:64px;transform:translate(-50%,-50%);opacity:.85}
.poster-lg{aspect-ratio:2/3;border-radius:var(--radius);min-height:320px}
.card-body{display:flex;flex-direction:column;gap:2px;padding:14px 16px}
.card-body strong{font-size:1rem;line-height:1.7}
.card-body small{color:var(--muted);font-size:.85rem}
.card-body .kind{margin-top:6px;font-size:.78rem;color:var(--brand);background:var(--soft);border-radius:999px;padding:0 10px;line-height:1.8;align-self:flex-start}
.blog-head{padding-block:56px 8px}
.blog-head h1{font-size:clamp(1.8rem,4.5vw,2.6rem);font-weight:800}
.checks{list-style:none;display:grid;gap:12px;margin-block:24px}
.checks li{display:flex;gap:16px;align-items:flex-start;background:var(--surface);border:1px solid var(--line);border-radius:var(--radius);padding:18px 20px}
.mk{flex:none;width:30px;height:30px;border-radius:50%;display:grid;place-items:center;font-weight:800;background:color-mix(in srgb,var(--ok) 16%,transparent);color:var(--ok)}
.checks li.no .mk{background:var(--soft);color:var(--muted)}
.checks strong{display:block;font-size:1rem}
.checks small{color:var(--muted);font-size:.9rem}
.detail{padding-block:40px 8px}
.detail-top{display:grid;grid-template-columns:280px 1fr;gap:32px;align-items:center}
.detail-info h1{font-size:clamp(1.6rem,4.5vw,2.2rem);line-height:1.6;font-weight:800}
.en-title{color:var(--muted);direction:ltr;text-align:right;margin-bottom:14px}
.meta{list-style:none;display:grid;grid-template-columns:repeat(auto-fill,minmax(180px,1fr));gap:10px 20px;margin-block:18px}
.meta li{display:flex;flex-direction:column;font-size:.95rem}
.meta span{color:var(--muted);font-size:.82rem}
.synopsis{margin-block:8px 4px}
.dl-table{width:100%;border-collapse:collapse;margin-block:20px;background:var(--surface);border:1px solid var(--line);border-radius:var(--radius);overflow:hidden}
.dl-table th,.dl-table td{padding:12px 16px;text-align:right;border-bottom:1px solid var(--line);font-size:.95rem}
.dl-table tr:last-child th,.dl-table tr:last-child td{border-bottom:0}
.dl-table th{color:var(--muted);font-weight:700;background:var(--soft)}
.link-box{background:var(--surface);border:1px dashed var(--brand);border-radius:var(--radius);padding:20px;margin-block:20px;overflow-x:auto}
.link-box code{direction:ltr;display:block;margin-top:8px;font-size:.95rem}
.note{color:var(--muted);font-size:.9rem}
.page{max-width:72ch;margin-inline:auto;padding-block:48px 24px}
.page h1{font-size:clamp(1.6rem,4.5vw,2.3rem);line-height:1.6;font-weight:800;margin-bottom:22px}
.page p{margin-bottom:18px;font-size:1.02rem}
.page a{color:var(--brand);text-decoration:underline;text-underline-offset:4px}
code{font-family:ui-monospace,Consolas,monospace;font-size:.88em;background:var(--soft);padding:1px 6px;border-radius:6px;direction:ltr;unicode-bidi:isolate}
.crumb{font-size:.9rem;color:var(--muted);margin-bottom:14px}
.back{display:inline-block;margin-top:32px;color:var(--brand);font-weight:700}
.site-footer{border-top:1px solid var(--line);color:var(--muted);font-size:.88rem}
.foot{display:flex;justify-content:space-between;flex-wrap:wrap;gap:10px;padding-block:24px}
@media (max-width:640px){nav{gap:12px;font-size:.88rem}.hero{padding-block:40px 24px}.feature{grid-template-columns:1fr}.detail-top{grid-template-columns:1fr}.poster-lg{max-width:260px}}
@media (prefers-reduced-motion:reduce){*{transition:none!important}.card:hover{transform:none}}
CSS

  # Posters: download each one into assets/posters/ (same-origin, so it loads
  # for every visitor, including where TMDB/Wikipedia are unreachable) and
  # append a per-title background rule to the stylesheet. Inline styles are
  # blocked by the CSP, so the background must live here. A failed download
  # falls back to the remote poster URL; a title with no URL gets only the
  # gradient. JPEG is requested explicitly (Accept: image/jpeg) and verified
  # by magic bytes, so a bad download never ships as a poster.
  mkdir -p "$SITE_ROOT/assets/posters"
  local pt p_slug p_genre p_poster p_dest p_grad p_c1 p_c2 p_img
  for pt in "${TITLES[@]}"; do
    IFS='|' read -r p_slug _ _ _ _ p_genre _ _ _ _ _ _ p_poster <<< "$pt"
    p_grad=$(genre_gradient "$p_genre")
    p_c1="${p_grad%%|*}"; p_c2="${p_grad##*|}"
    p_img=""
    if [ -n "$p_poster" ]; then
      p_dest="$SITE_ROOT/assets/posters/$p_slug.jpg"
      # Reuse a valid poster already on disk (faster re-runs; also lets an
      # operator place a file by hand when a host blocks the server's IP).
      if [ -s "$p_dest" ] \
         && [ "$(stat -c%s "$p_dest" 2>/dev/null || echo 0)" -gt 5000 ] \
         && [ "$(head -c 2 "$p_dest" | od -An -tx1 | tr -d ' \n')" = "ffd8" ]; then
        p_img="/assets/posters/$p_slug.jpg"
      elif curl -fsSL --max-time 30 -H 'Accept: image/jpeg' -o "$p_dest" "$p_poster" 2>/dev/null \
         && [ "$(stat -c%s "$p_dest" 2>/dev/null || echo 0)" -gt 5000 ] \
         && [ "$(head -c 2 "$p_dest" | od -An -tx1 | tr -d ' \n')" = "ffd8" ]; then
        p_img="/assets/posters/$p_slug.jpg"
      else
        rm -f "$p_dest"
        p_img="$p_poster"
        warn "Poster download failed for $p_slug; using remote URL."
      fi
    fi
    if [ -n "$p_img" ]; then
      printf '.poster-%s{background:url(%s) center/cover no-repeat,linear-gradient(135deg,%s,%s)}\n' \
        "$p_slug" "$p_img" "$p_c1" "$p_c2" >> "$SITE_ROOT/assets/style.css"
    else
      printf '.poster-%s{background:linear-gradient(135deg,%s,%s)}\n' \
        "$p_slug" "$p_c1" "$p_c2" >> "$SITE_ROOT/assets/style.css"
    fi
  done

  cat > "$SITE_ROOT/favicon.svg" <<'SVG'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect width="64" height="64" rx="14" fill="#1f4d45"/><path d="M32 13l17 6v13c0 10-7 17-17 21-10-4-17-11-17-21V19z" fill="none" stroke="#f0866c" stroke-width="4" stroke-linejoin="round"/><path d="M24 33l6 6 10-11" fill="none" stroke="#faf8f3" stroke-width="4" stroke-linecap="round" stroke-linejoin="round"/></svg>
SVG

  # Featured title = highest rated.
  local feat_slug feat_rec feat_fa feat_en feat_year feat_genre feat_syn feat_poster
  feat_slug=$(titles_popular | head -n1)
  feat_rec=$(title_record "$feat_slug")
  IFS='|' read -r _ feat_fa feat_en _ feat_year feat_genre _ _ _ feat_syn _ _ feat_poster <<< "$feat_rec"

  layout index.html "دانلود فیلم و سریال با دوبله فارسی | $DOMAIN" "دانلود فیلم و سریال با دوبله و زیرنویس فارسی، کیفیت 480p و 720p و 1080p." "/" 0 <<EOF
<section class="hero">
  <span class="eyebrow">دانلود فیلم و سریال</span>
  <h1>فیلم و سریال را با دوبله و زیرنویس فارسی دانلود کنید</h1>
  <p class="lead">آرشیو فیلم‌های روز دنیا و سریال‌های پرطرفدار، با کیفیت‌های 480p و 720p و 1080p و زیرنویس فارسی چسبیده. بدون ثبت‌نام، با لینک مستقیم.</p>
  <form class="search-box" action="/search/" method="get" role="search">
    <input type="search" name="q" placeholder="نام فیلم یا سریال را جستجو کنید…" aria-label="جستجو">
    <button type="submit">جستجو</button>
  </form>
  <div class="feature">
    $(poster_html "$feat_slug" "$feat_fa" "$feat_en" "$feat_year" "$feat_genre" large "$feat_poster")
    <div class="feature-info">
      <span class="eyebrow">پیشنهاد ویژه</span>
      <h2>$feat_fa</h2>
      <p class="en-title">$feat_en ($feat_year)</p>
      <p class="lead-sm">$feat_syn</p>
      <span class="status"><span class="dot"></span>BluRay 1080p · دوبله فارسی</span>
      <div class="cta"><a class="btn" href="/title/$feat_slug.html">مشاهده و دانلود</a><a class="btn ghost" href="/popular/">محبوب‌ترین‌ها</a></div>
    </div>
  </div>
</section>
<section class="section">
  <div class="sec-head"><h2>ژانرها</h2><a href="/genres/">همه ژانرها</a></div>
  <div class="chips">
$(for g in "${GENRES[@]}"; do IFS='|' read -r gs gn <<< "$g"; printf '    <a class="chip" href="/genre/%s/">%s</a>\n' "$gs" "$gn"; done)
  </div>
</section>
<section class="section">
  <div class="sec-head"><h2>جدیدترین‌ها</h2><a href="/new/">همه جدیدترین‌ها</a></div>
  <div class="cards">
$(for s in $(titles_newest | head -n 10); do title_card "$s"; done)
  </div>
</section>
<section class="section">
  <div class="sec-head"><h2>محبوب‌ترین‌ها</h2><a href="/popular/">همه محبوب‌ترین‌ها</a></div>
  <div class="cards">
$(for s in $(titles_popular | head -n 10); do title_card "$s"; done)
  </div>
</section>
EOF

  # List pages: movies, series, new, popular, genres index, search index.
  write_list_page "movies/index.html" "فیلم‌ها" "همه فیلم‌ها با دوبله و زیرنویس فارسی." "/movies/" movie "$(titles_of_kind movie | tr '\n' ' ')"
  write_list_page "series/index.html" "سریال‌ها" "همه سریال‌ها با دوبله و زیرنویس فارسی." "/series/" series "$(titles_of_kind series | tr '\n' ' ')"
  write_list_page "new/index.html" "جدیدترین‌ها" "تازه‌ترین فیلم‌ها و سریال‌های اضافه‌شده." "/new/" new "$(titles_newest | tr '\n' ' ')"
  write_list_page "popular/index.html" "محبوب‌ترین‌ها" "پربیننده‌ترین فیلم‌ها و سریال‌ها بر اساس امتیاز." "/popular/" popular "$(titles_popular | tr '\n' ' ')"

  {
    echo '<section class="blog-head"><h1>ژانرها</h1><p class="lead">فیلم و سریال را بر اساس ژانر پیدا کنید.</p></section>'
    echo '<section class="section"><div class="chips">'
    for g in "${GENRES[@]}"; do IFS='|' read -r gs gn <<< "$g"; printf '  <a class="chip" href="/genre/%s/">%s</a>\n' "$gs" "$gn"; done
    echo '</div></section>'
  } > /tmp/genres-body-$$.html
  layout "genres/index.html" "ژانرها | $DOMAIN" "همه ژانرهای فیلم و سریال." "/genres/" 0 < /tmp/genres-body-$$.html
  rm -f /tmp/genres-body-$$.html

  local g gs gn
  for g in "${GENRES[@]}"; do
    IFS='|' read -r gs gn <<< "$g"
    write_list_page "genre/$gs/index.html" "ژانر $gn" "فیلم‌ها و سریال‌های ژانر $gn با دوبله و زیرنویس فارسی." "/genre/$gs/" genre "$(titles_of_genre "$gs" | tr '\n' ' ')"
  done

  # Search page: the form submits here; the full catalogue is listed below it.
  {
    echo '<section class="blog-head"><h1>جستجو</h1><p class="lead">نام فیلم یا سریال را بنویسید؛ فهرست کامل عناوین اینجاست.</p></section>'
    echo '<form class="search-box" action="/search/" method="get" role="search"><input type="search" name="q" placeholder="نام فیلم یا سریال…" aria-label="جستجو"><button type="submit">جستجو</button></form>'
    echo '<section class="section"><div class="cards">'
    for s in $(titles_newest); do title_card "$s"; done
    echo '</div></section>'
  } > /tmp/search-body-$$.html
  layout "search/index.html" "جستجو | $DOMAIN" "جستجوی فیلم و سریال." "/search/" 0 < /tmp/search-body-$$.html
  rm -f /tmp/search-body-$$.html

  # Per-title pages: detail, download, one page per quality.
  local t slug
  for t in "${TITLES[@]}"; do
    IFS='|' read -r slug _ <<< "$t"
    write_title_page "$slug"
    write_download_page "$slug"
    for q in 480p 720p 1080p; do write_quality_page "$slug" "$q"; done
  done

  layout about.html "درباره | $DOMAIN" "این سایت چیست و چطور کار می‌کند." "/about" 0 <<'EOF'
<section class="page"><h1>درباره این سایت</h1>
<p>این سایت آرشیوی از فیلم‌ها و سریال‌های روز دنیاست؛ با دوبله فارسی، زیرنویس فارسی و کیفیت‌های 480p و 720p و 1080p. هر هفته عنوان‌های تازه اضافه می‌شوند.</p>
<p>همه لینک‌ها مستقیم‌اند و نیازی به ثبت‌نام نیست. اگر لینکی خراب بود یا فیلمی را پیدا نکردید، از صفحه تماس خبر بدهید.</p>
<p>این سایت فقط لینک دانلود نمایش می‌دهد و فایل‌ها روی سرورهای میزبان دیگر نگهداری می‌شوند.</p>
</section>
EOF

  layout contact.html "تماس | $DOMAIN" "راه‌های ارتباط با مدیریت سایت" "/contact" 0 <<EOF
<section class="page"><h1>تماس</h1>
<p>برای درخواست فیلم یا سریال، گزارش لینک خراب یا پیشنهاد ایمیل بزنید:</p>
<p><a href="mailto:hello@$DOMAIN">hello@$DOMAIN</a></p>
<p>گزارش مشکلات امنیتی را هم به همین نشانی بفرستید. جزئیات بیشتر در <a href="/.well-known/security.txt">security.txt</a> آمده است.</p>
</section>
EOF

  layout privacy.html "حریم خصوصی | $DOMAIN" "سیاست حریم خصوصی این سایت" "/privacy" 0 <<'EOF'
<section class="page"><h1>حریم خصوصی</h1>
<p>این سایت کوکی، ابزار ردیابی یا اسکریپت شخص ثالث ندارد و نیازی به حساب کاربری نیست.</p>
<p>سرور، مانند هر وب‌سروری، نشانی آی‌پی و زمان درخواست‌ها را در فایل‌های لاگ ثبت می‌کند. این داده‌ها فقط برای امنیت و عیب‌یابی نگهداری می‌شوند و به اشخاص ثالث داده نمی‌شوند.</p>
</section>
EOF

  layout 404.html "صفحه پیدا نشد | $DOMAIN" "صفحه‌ای با این نشانی پیدا نشد." "-" 1 <<'EOF'
<section class="page"><h1>صفحه پیدا نشد</h1><p>این نشانی وجود ندارد. <a href="/">بازگشت به خانه</a></p></section>
EOF

  layout 50x.html "خطای سرور | $DOMAIN" "خطای داخلی سرور." "-" 1 <<'EOF'
<section class="page"><h1>خطای سرور</h1><p>مشکلی پیش آمده است. لطفاً کمی بعد دوباره تلاش کنید. <a href="/">بازگشت به خانه</a></p></section>
EOF

  local today rfc_now slug p
  today=$(date +%F); rfc_now=$(date -R)

  printf 'User-agent: *\nAllow: /\nSitemap: https://%s/sitemap.xml\n' "$DOMAIN" > "$SITE_ROOT/robots.txt"

  {
    echo '<?xml version="1.0" encoding="UTF-8"?>'
    echo '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'
    printf '  <url><loc>https://%s/</loc><lastmod>%s</lastmod></url>\n' "$DOMAIN" "$today"
    for p in movies series genres new popular search about contact privacy security; do
      printf '  <url><loc>https://%s/%s</loc><lastmod>%s</lastmod></url>\n' "$DOMAIN" "$p" "$today"
    done
    for g in "${GENRES[@]}"; do
      IFS='|' read -r gs _ <<< "$g"
      printf '  <url><loc>https://%s/genre/%s/</loc><lastmod>%s</lastmod></url>\n' "$DOMAIN" "$gs" "$today"
    done
    for t in "${TITLES[@]}"; do
      IFS='|' read -r slug _ <<< "$t"
      printf '  <url><loc>https://%s/title/%s.html</loc><lastmod>%s</lastmod></url>\n' "$DOMAIN" "$slug" "$today"
      printf '  <url><loc>https://%s/title/%s-download.html</loc><lastmod>%s</lastmod></url>\n' "$DOMAIN" "$slug" "$today"
      for q in 480p 720p 1080p; do
        printf '  <url><loc>https://%s/title/%s-%s.html</loc><lastmod>%s</lastmod></url>\n' "$DOMAIN" "$slug" "$q" "$today"
      done
    done
    echo '</urlset>'
  } > "$SITE_ROOT/sitemap.xml"

  {
    echo '<?xml version="1.0" encoding="UTF-8"?>'
    echo '<rss version="2.0"><channel>'
    printf '<title>%s — جدیدترین فیلم و سریال‌ها</title><link>https://%s/</link><description>دانلود فیلم و سریال با دوبله و زیرنویس فارسی</description><language>fa</language><lastBuildDate>%s</lastBuildDate>\n' "$DOMAIN" "$DOMAIN" "$rfc_now"
    local i=0 pub
    while IFS= read -r slug; do
      [ "$i" -ge 10 ] && break
      local rec fa en syn
      rec=$(title_record "$slug"); [ -n "$rec" ] || continue
      IFS='|' read -r _ fa en _ _ _ _ _ _ syn _ <<< "$rec"
      pub=$(date -R -d "$today -$i days" 2>/dev/null || date -R)
      printf '<item><title>%s (%s)</title><link>https://%s/title/%s.html</link><guid>https://%s/title/%s.html</guid><pubDate>%s</pubDate><description>%s</description></item>\n' \
        "$fa" "$en" "$DOMAIN" "$slug" "$DOMAIN" "$slug" "$pub" "$syn"
      i=$((i + 1))
    done < <(titles_newest)
    echo '</channel></rss>'
  } > "$SITE_ROOT/feed.xml"

  printf 'Contact: mailto:hello@%s\nExpires: %s\nPreferred-Languages: fa, en\nCanonical: https://%s/.well-known/security.txt\n' \
    "$DOMAIN" "$(date -u -d '+1 year' +%Y-%m-%dT%H:%M:%SZ)" "$DOMAIN" > "$SITE_ROOT/.well-known/security.txt"

  ok "Site files built"
}

# ============================ Version and nginx helpers ======================
ver_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]; }

nginx_version() {
  nginx -v 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n1 || true
}

nginx_has_http3() {
  local v ver
  v=$(nginx -V 2>&1 || true)
  ver=$(nginx_version)
  if [[ "$v" == *--with-http_v3_module* ]] && [ -n "$ver" ] && ver_ge "$ver" 1.25.0; then
    return 0
  fi
  return 1
}

install_nginx_official() {
  local os_id codename
  os_id=$(. /etc/os-release && echo "${ID:-ubuntu}")
  codename=$(. /etc/os-release && echo "${VERSION_CODENAME:-noble}")
  info "Installing nginx from the official nginx.org repository (for HTTP/3)"
  install -d -m 755 /usr/share/keyrings
  if ! curl -fsSL https://nginx.org/keys/nginx_signing.key | gpg --dearmor --yes -o "$NGINX_KEYRING"; then
    warn "Could not fetch the nginx.org repository key."
    return 1
  fi
  echo "deb [signed-by=$NGINX_KEYRING] http://nginx.org/packages/$os_id $codename nginx" > "$NGINX_REPO_LIST"
  apt-get update -qq || true
  if ! apt-get install -y -qq -o Dpkg::Options::=--force-confnew nginx; then
    warn "Installing from the nginx.org repository failed for '$codename'."
    rm -f "$NGINX_REPO_LIST"
    apt-get update -qq || true
    return 1
  fi
  ok "nginx $(nginx_version) installed"
  return 0
}

ensure_sites_include() {
  local line='include /etc/nginx/sites-enabled/*;'
  mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled
  if grep -qE 'include[[:space:]]+/etc/nginx/sites-enabled/\*;' "$NGINX_MAIN"; then
    return 0
  fi
  cp -f "$NGINX_MAIN" "$NGINX_MAIN.bak"
  awk -v inc="    $line" '{ print } !done && /^[ \t]*http[ \t]*[{]/ { print inc; done = 1 }' "$NGINX_MAIN.bak" > "$NGINX_MAIN"
  if ! grep -qE 'include[[:space:]]+/etc/nginx/sites-enabled/\*;' "$NGINX_MAIN"; then
    cp -f "$NGINX_MAIN.bak" "$NGINX_MAIN"
    die "No http block found in $NGINX_MAIN. Backup: $NGINX_MAIN.bak"
  fi
  if ! nginx -t >/tmp/nginx-check.log 2>&1; then
    cp -f "$NGINX_MAIN.bak" "$NGINX_MAIN"
    cat /tmp/nginx-check.log >&2
    die "Adding the include broke nginx; the change was reverted."
  fi
  ok "Added the sites-enabled include to nginx.conf"
}

HTTP_ONLY_CONF() {
  local l80_v6=""
  if [ "$HAS_V6" -eq 1 ]; then l80_v6="listen [::]:80 default_server;"; fi
  cat > "$CONF" <<EOF
# install-site
server {
    listen 80 default_server;
    $l80_v6
    server_name _;
    location ^~ /.well-known/acme-challenge/ { root $ACME_ROOT; default_type text/plain; }
    location / { return 301 https://$DOMAIN\$request_uri; }
}
EOF
}

write_nginx_conf() {
  local pq="$1" h3="$2" ocsp="$3" tls_l4 tls_l6="" l80_v6="" h3_l4="" h3_l6="" h3_dir="" alt="" pq_line="" ocsp_line=""

  if [ -n "$LOCAL_PORT" ]; then
    tls_l4="listen 127.0.0.1:$LOCAL_PORT ssl$H2L default_server;"
  else
    tls_l4="listen 443 ssl$H2L default_server;"
    if [ "$HAS_V6" -eq 1 ]; then tls_l6="listen [::]:443 ssl$H2L default_server;"; fi
  fi
  if [ "$HAS_V6" -eq 1 ]; then l80_v6="listen [::]:80 default_server;"; fi
  if [ "$h3" -eq 1 ]; then
    h3_l4="listen 443 quic reuseport;"
    if [ "$HAS_V6" -eq 1 ]; then h3_l6="listen [::]:443 quic reuseport;"; fi
    h3_dir="http3 on;
    quic_retry on;"
    alt="add_header Alt-Svc 'h3=\":443\"; ma=86400' always;"
  fi
  if [ "$pq" -eq 1 ]; then pq_line="ssl_ecdh_curve X25519MLKEM768:X25519:prime256v1;"; fi
  if [ "$ocsp" -eq 1 ]; then
    ocsp_line="ssl_stapling on;
    ssl_stapling_verify on;
    ssl_trusted_certificate $LIVE/fullchain.pem;
    resolver 1.1.1.1 8.8.8.8 valid=300s;
    resolver_timeout 5s;"
  fi

  cat > "$CONF" <<EOF
# install-site
server {
    listen 80 default_server;
    $l80_v6
    server_name _;
    location ^~ /.well-known/acme-challenge/ { root $ACME_ROOT; default_type text/plain; }
    location / { return 301 https://$DOMAIN\$request_uri; }
}

server {
    $tls_l4
    $tls_l6
    $h3_l4
    $h3_l6
    $H2D
    $h3_dir
    server_name $DOMAIN;
    # The site may listen on a private local port (e.g. 127.0.0.1:8444
    # behind a stream router on 443). Never leak that port in redirects:
    # a directory redirect must stay https://$DOMAIN/... with no port.
    port_in_redirect off;

    ssl_certificate     $LIVE/fullchain.pem;
    ssl_certificate_key $LIVE/privkey.pem;
    ssl_protocols TLSv1.3;
    $pq_line
    $ocsp_line
    ssl_prefer_server_ciphers off;
    ssl_session_cache shared:SSL:10m;
    ssl_session_timeout 1d;
    ssl_session_tickets off;

    limit_req zone=sitelimit burst=60 nodelay;

    add_header Strict-Transport-Security "max-age=31536000" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;
    add_header Permissions-Policy "geolocation=(), microphone=(), camera=()" always;
    add_header Content-Security-Policy "default-src 'self'; img-src 'self' data: https://image.tmdb.org https://upload.wikimedia.org https://www.dvdsreleasedates.com https://www.cinemaclock.com; style-src 'self'; font-src 'self'; script-src 'none'; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'self'" always;
    $alt

    gzip on;
    gzip_vary on;
    gzip_min_length 512;
    gzip_types text/css text/plain application/xml application/rss+xml image/svg+xml;

    root $SITE_ROOT;
    index index.html;
    autoindex off;
    error_page 404 /404.html;
    error_page 500 502 503 504 /50x.html;

    location ~ /\.(?!well-known) { return 404; }
    location ~ ^/(fonts|assets)/ { expires 30d; }
    location = /favicon.ico { return 301 /favicon.svg; }
    location / { try_files \$uri \$uri.html \$uri/ =404; }
}
EOF
}

# ============================ OpenSSL 3.5 management =========================
openssl_has_mlkem() {
  local v
  v=$(openssl version 2>/dev/null | awk '{print $2}' || true)
  if [ -n "$v" ] && ver_ge "$v" 3.5.0; then return 0; fi
  return 1
}

# Link nginx to the isolated OpenSSL 3.5 build. nginx must be stopped first:
# patchelf cannot rewrite a running binary ("Text file busy"). The apt hook
# is written before patchelf so it is created even if patchelf fails.
# Returns 0 on success; warns (but never aborts the caller) on failure.
link_nginx_openssl() {
  cat > /etc/apt/apt.conf.d/99-nginx-pq-rpath <<'APT'
DPkg::Post-Invoke { "if [ -x /usr/bin/patchelf ] && [ -d /opt/openssl-pq ] && [ -x /usr/sbin/nginx ]; then /usr/bin/patchelf --set-rpath /opt/openssl-pq/lib64:/opt/openssl-pq/lib /usr/sbin/nginx 2>/dev/null || true; fi"; };
APT
  if ! command -v patchelf >/dev/null 2>&1 || [ ! -x /usr/sbin/nginx ]; then
    warn "patchelf or nginx is missing; cannot link nginx to OpenSSL 3.5."
    return 1
  fi
  local was_active=0
  if systemctl is-active --quiet nginx 2>/dev/null; then was_active=1; fi
  if [ "$was_active" -eq 1 ]; then
    systemctl stop nginx || warn "Could not stop nginx before patchelf."
  fi
  if patchelf --set-rpath "/opt/openssl-pq/lib64:/opt/openssl-pq/lib" /usr/sbin/nginx; then
    ok "nginx linked to OpenSSL 3.5"
  else
    warn "patchelf failed; nginx keeps using the system OpenSSL."
  fi
  if [ "$was_active" -eq 1 ]; then
    # A full restart (not reload) is required: the master process must
    # re-exec to load the new libraries.
    systemctl start nginx || warn "Could not restart nginx after patchelf."
  fi
  return 0
}

# Isolated OpenSSL 3.5 install in /opt/openssl-pq, linked into nginx.
install_openssl_pq() {
  if [ -x /opt/openssl-pq/bin/openssl ] && { [ -f /opt/openssl-pq/lib64/libssl.so.3 ] || [ -f /opt/openssl-pq/lib/libssl.so.3 ]; }; then
    ln -sf /opt/openssl-pq/bin/openssl /usr/local/bin/openssl
    link_nginx_openssl || warn "Could not link the existing OpenSSL 3.5 build to nginx."
    if nginx -V 2>&1 | grep -qE 'OpenSSL 3\.[5-9]'; then
      ok "OpenSSL 3.5 is already installed and linked to nginx"
      return 0
    fi
    warn "The existing OpenSSL 3.5 build could not be linked; rebuilding it."
  fi

  info "Compiling isolated OpenSSL 3.5.0 to enable X25519MLKEM768 (about 2-5 minutes)..."
  apt-get install -y -qq build-essential perl zlib1g-dev patchelf curl >/dev/null || {
    warn "Installing the build tools failed."
    return 1
  }

  local tmp="/tmp/openssl-3.5-build"
  rm -rf "$tmp" && mkdir -p "$tmp"
  local url1="https://github.com/openssl/openssl/releases/download/openssl-3.5.0/openssl-3.5.0.tar.gz"
  local url2="https://www.openssl.org/source/openssl-3.5.0.tar.gz"

  if ! curl -fsSL --max-time 120 "$url1" | tar xz -C "$tmp" --strip-components=1 2>/dev/null; then
    if ! curl -fsSL --max-time 120 "$url2" | tar xz -C "$tmp" --strip-components=1 2>/dev/null; then
      warn "Downloading the OpenSSL 3.5.0 source failed."
      rm -rf "$tmp"
      return 1
    fi
  fi

  (
    cd "$tmp"
    ./Configure --prefix=/opt/openssl-pq --openssldir=/opt/openssl-pq/ssl shared zlib \
      -Wl,-rpath,/opt/openssl-pq/lib64 -Wl,-rpath,/opt/openssl-pq/lib >/dev/null 2>&1
    make -j"$(nproc)" >/dev/null 2>&1
    make install_sw >/dev/null 2>&1
  ) || {
    warn "Compiling OpenSSL 3.5 failed."
    rm -rf "$tmp"
    return 1
  }
  rm -rf "$tmp"

  ln -sf /opt/openssl-pq/bin/openssl /usr/local/bin/openssl
  link_nginx_openssl || warn "OpenSSL 3.5 was installed, but linking it to nginx failed."

  ok "OpenSSL 3.5.0 installed and nginx linked to it"
  return 0
}

# ============================ OS upgrade (optional) ==========================
STATE_DIR="/var/lib/install-site"
RESUME_UNIT="/etc/systemd/system/install-site-resume.service"
OS_RUNNER="$STATE_DIR/os-upgrade.sh"

build_resume_args() {
  local a=("$DOMAIN")
  if [ -n "$EMAIL" ]; then a+=(-e "$EMAIL"); fi
  if [ -n "$LOCAL_PORT" ]; then a+=(--local "$LOCAL_PORT"); fi
  if [ "$AUTO" -eq 1 ]; then a+=(--auto); fi
  if [ "$CA" = google ]; then a+=(--ca google --eab-kid "$EAB_KID" --eab-hmac "$EAB_HMAC"); fi
  if [ "$STAGING" -eq 1 ]; then a+=(--staging); fi
  if [ "$FORCE" -eq 1 ]; then a+=(--force); fi
  if [ "$OVERWRITE" -eq 1 ]; then a+=(--overwrite-site); fi
  if [ "$NO_FW" -eq 1 ]; then a+=(--no-firewall); fi
  if [ "$NO_DRY" -eq 1 ]; then a+=(--no-dryrun); fi
  if [ "$NO_NGINX_REPO" -eq 1 ]; then a+=(--no-nginx-repo); fi
  if [ "$NO_BUILD_OPENSSL" -eq 1 ]; then a+=(--no-build-openssl); fi
  if [ -n "$REPLACE_DOMAIN" ]; then a+=(--replace "$REPLACE_DOMAIN"); fi
  RESUME_ARGS="${a[*]}"
  return 0
}

write_resume_unit() {
  build_resume_args
  mkdir -p "$STATE_DIR"
  if [ "$SCRIPT_SELF" != "$STATE_DIR/install-site.sh" ]; then
    install -m 700 "$SCRIPT_SELF" "$STATE_DIR/install-site.sh"
  fi
  cat > "$RESUME_UNIT" <<EOF
[Unit]
Description=Resume the site install after the OS upgrade
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/bin/bash $STATE_DIR/install-site.sh $RESUME_ARGS --after-upgrade
StandardOutput=append:/var/log/install-site-resume.log
StandardError=append:/var/log/install-site-resume.log

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable install-site-resume.service >/dev/null 2>&1
  return 0
}

write_os_runner() {
  mkdir -p "$STATE_DIR"
  cat > "$OS_RUNNER" <<'RUNNER'
#!/bin/bash
LOG=/var/log/install-site-os-upgrade.log
{
  echo "Upgrade started: $(date)"
  do-release-upgrade -f DistUpgradeViewNonInteractive
  rc=$?
  echo "Upgrade finished with code $rc: $(date)"
  if [ "$rc" -eq 0 ]; then
    echo "Rebooting the server..."
    systemctl reboot
  else
    systemctl disable install-site-resume.service >/dev/null 2>&1 || true
    echo "Upgrade failed; automatic resume disabled."
  fi
} >> "$LOG" 2>&1
RUNNER
  chmod 700 "$OS_RUNNER"
  return 0
}

os_upgrade_flow() {
  export DEBIAN_FRONTEND=noninteractive

  if ! grep -q '^ID=ubuntu' /etc/os-release; then
    die "Automatic OS upgrade is only supported on Ubuntu."
  fi
  if openssl_has_mlkem; then
    ok "OpenSSL is already 3.5 or newer; no OS upgrade needed."
    return 0
  fi

  info "Checking whether an OS upgrade is possible"
  apt-get update -qq || true
  apt-get install -y -qq update-manager-core curl >/dev/null
  if [ -f /etc/update-manager/release-upgrades ]; then
    if grep -q '^Prompt=' /etc/update-manager/release-upgrades; then
      sed -i 's/^Prompt=.*/Prompt=lts/' /etc/update-manager/release-upgrades
    else
      echo 'Prompt=lts' >> /etc/update-manager/release-upgrades
    fi
  fi

  local check new_rel free_gb xray_state backup p paths ans
  check=$(do-release-upgrade -c 2>&1 || true)
  new_rel=$(printf '%s\n' "$check" | grep 'New release' | head -n1 || true)
  if [ -z "$new_rel" ]; then
    die "No new LTS release is available for this server yet. Try again later."
  fi
  ok "$new_rel"

  free_gb=$(df -BG --output=avail / | tail -n1 | tr -dc '0-9' || true)
  if [ "${free_gb:-0}" -lt 6 ]; then
    die "Not enough free space; at least 6 GB is required (now: ${free_gb:-0} GB)."
  fi

  xray_state=$(systemctl is-active xray 2>/dev/null || true)
  info "Xray status before upgrade: ${xray_state:-not installed}"

  warn "This will upgrade the OS and reboot the server."
  echo "    • Estimated time: 30 to 60 minutes"
  echo "    • The site and Xray will be down for a while"
  echo "    • A backup is taken first"
  echo "    • After the reboot, the site install resumes automatically"
  echo "    • If SSH does not come back, use the VPS console"
  if [ "$YES_UPGRADE" -ne 1 ]; then
    if [ "$AUTO" -eq 1 ] || [ ! -t 0 ]; then
      die "Non-interactive run: use --yes-upgrade-os to confirm the OS upgrade."
    fi
    read -r -p "Type UPGRADE to continue: " ans
    if [ "$ans" != "UPGRADE" ]; then die "Cancelled."; fi
  fi

  backup="/root/install-site-backup-$(date +%F-%H%M).tgz"
  paths=()
  for p in /etc/nginx /etc/letsencrypt /var/www /usr/local/etc/xray /etc/xray; do
    if [ -e "$p" ]; then paths+=("$p"); fi
  done
  info "Creating backup: $backup"
  if ! tar czf "$backup" "${paths[@]}" 2>/dev/null; then
    die "Backup failed; upgrade aborted."
  fi
  ok "Backup created: $backup"

  info "Preparing the upgrade"
  if [ -f "$NGINX_REPO_LIST" ]; then mv -f "$NGINX_REPO_LIST" "$NGINX_REPO_LIST.disabled"; fi
  apt-get update -qq || true
  if ! apt-get full-upgrade -y -qq -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold; then
    die "Updating packages before the upgrade failed."
  fi

  write_resume_unit
  write_os_runner

  info "Starting the upgrade in the background"
  systemd-run --unit=install-site-os-upgrade --collect \
    --description="OS upgrade for install-site" \
    /bin/bash "$OS_RUNNER" >/dev/null
  ok "Upgrade started. When it finishes, the server reboots and the site install resumes automatically."
  echo "    Upgrade log:  tail -f /var/log/install-site-os-upgrade.log"
  echo "    Resume log:   tail -f /var/log/install-site-resume.log"
  exit 0
}

# ============================ Domain management ==============================
MANAGED_SIG="script-src 'none'; object-src 'none'; base-uri 'self'; form-action 'self'"

normalize_domain() {
  local d="${1,,}"
  d="${d#http*://}"; d="${d%%/*}"; d="${d%.}"
  printf '%s' "$d"
}

validate_domain() {
  [[ "$1" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,}$ ]] || die "Invalid domain: $1"
}

# List sites created by this script.
list_managed() {
  local f
  for f in /etc/nginx/sites-available/*; do
    [ -f "$f" ] || continue
    if grep -qsF -e 'install-site' -e "$MANAGED_SIG" "$f"; then
      basename "$f"
    fi
  done
}

choose_managed() {
  local -a list=()
  local d sel i=1
  while IFS= read -r d; do list+=("$d"); done < <(list_managed)
  if [ "${#list[@]}" -eq 0 ]; then
    warn "No site created by this script was found."
    return 1
  fi
  echo "Existing sites:"
  for d in "${list[@]}"; do
    echo "  $i) $d"
    i=$((i + 1))
  done
  read -r -p "Enter a number or a domain name: " sel
  if [[ "$sel" =~ ^[0-9]+$ ]] && [ "$sel" -ge 1 ] && [ "$sel" -le "${#list[@]}" ]; then
    CHOSEN="${list[$((sel - 1))]}"
    return 0
  fi
  sel=$(normalize_domain "$sel")
  for d in "${list[@]}"; do
    if [ "$d" = "$sel" ]; then CHOSEN="$d"; return 0; fi
  done
  warn "That entry is not in the list."
  return 1
}

interactive_menu() {
  local choice old
  while true; do
    echo
    echo "${C}========== Site management ==========${N}"
    echo "  1) Install the site on a new domain"
    echo "  2) Change domain (remove the old one, install the new one)"
    echo "  3) Change the ACME account email (no reinstall)"
    echo "  4) Remove a domain completely"
    echo "  0) Exit"
    read -r -p "Your choice: " choice
    case "$choice" in
      1)
        read -r -p "New domain name: " DOMAIN
        ACTION="install"; return 0 ;;
      2)
        choose_managed || continue
        old="$CHOSEN"
        read -r -p "New domain: " DOMAIN
        REPLACE_DOMAIN="$old"; ACTION="install"; return 0 ;;
      3)
        read -r -p "New email: " EMAIL
        ACTION="email"; return 0 ;;
      4)
        choose_managed || continue
        DOMAIN="$CHOSEN"; ACTION="remove"; return 0 ;;
      0) exit 0 ;;
      *) warn "Invalid option." ;;
    esac
  done
}

# Remove a domain completely: nginx config, certificate, site files (with backup).
remove_site() {
  local d="$1"
  local conf="/etc/nginx/sites-available/$d"
  local link="/etc/nginx/sites-enabled/$d"
  local root="/var/www/$d"
  local le_live="/etc/letsencrypt/live/$d"
  local le_renew="/etc/letsencrypt/renewal/$d.conf"

  [ -n "$d" ] || die "No domain given to remove."
  if [ ! -e "$conf" ] && [ ! -L "$link" ] && [ ! -d "$root" ] && [ ! -d "$le_live" ] && [ ! -f "$le_renew" ]; then
    warn "Nothing of $d was found on this server."
    return 0
  fi

  info "Removing site $d"

  if systemctl is-active --quiet xray 2>/dev/null; then
    warn "Xray is active. If its Reality serverNames point to $d, change them to the new domain."
  fi

  rm -f "$link" "$conf"
  if command -v nginx >/dev/null 2>&1; then
    if nginx -t >/tmp/nginx-remove.log 2>&1; then
      if systemctl is-active --quiet nginx; then systemctl reload nginx; fi
      ok "nginx config for $d removed"
    else
      cat /tmp/nginx-remove.log >&2
      warn "nginx has errors after removing the config; please check."
    fi
    rm -f /tmp/nginx-remove.log
  fi

  if [ -d "$le_live" ] || [ -f "$le_renew" ]; then
    if certbot delete --cert-name "$d" --non-interactive </dev/null >/tmp/certbot-delete.log 2>&1; then
      ok "Certificate for $d removed"
    else
      cat /tmp/certbot-delete.log >&2
      warn "Removing the certificate failed. Manual: certbot delete --cert-name $d"
    fi
    rm -f /tmp/certbot-delete.log
  fi

  if [ -d "$root" ]; then
    local bk
    bk="/root/install-site-removed-$d-$(date +%F-%H%M).tgz"
    if tar czf "$bk" -C /var/www "$d" 2>/dev/null; then
      ok "Site files backed up to: $bk"
      rm -rf -- "$root"
      ok "Site folder $root removed"
    else
      warn "Backup failed; the site folder was not removed."
    fi
  fi

  ok "Site $d removed. nginx, OpenSSL, firewall, Xray and other sites were left untouched."
}

# Change the ACME account email without reinstalling.
update_email() {
  local new="$1"
  command -v certbot >/dev/null 2>&1 || die "certbot is not installed; install a site first."
  info "Updating the ACME account email to $new"
  if certbot update_account --email "$new" --non-interactive --agree-tos >/tmp/certbot-email.log 2>&1; then
    ok "ACME account email updated"
  else
    cat /tmp/certbot-email.log >&2
    die "Updating the email failed."
  fi
  rm -f /tmp/certbot-email.log
}

# Disable other sites created by this script so default_server does not clash.
disable_other_managed() {
  local keep="$1" f name
  for f in /etc/nginx/sites-enabled/*; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    name=$(basename "$f")
    if [ "$name" = "$keep" ]; then continue; fi
    if grep -qsF -e 'install-site' -e "$MANAGED_SIG" "$f"; then
      rm -f "$f"
      warn "Previous site '$name' was disabled to avoid clashing with the new domain (its files were not deleted)."
    fi
  done
}

# ============================ Initial checks =================================
[ "${EUID:-$(id -u)}" -eq 0 ] || die "Run as root (sudo)."
command -v apt-get >/dev/null 2>&1 || die "Only Debian/Ubuntu is supported."

DOMAIN=""; EMAIL=""; LOCAL_PORT=""; CA="letsencrypt"; EAB_KID=""; EAB_HMAC=""
STAGING=0; FORCE=0; OVERWRITE=0; NO_FW=0; NO_DRY=0; NO_NGINX_REPO=0; NO_BUILD_OPENSSL=0
UPGRADE_OS=0; YES_UPGRADE=0; AFTER_UPGRADE=0; RESUME_ARGS=""; AUTO=0
ACTION="none"; REPLACE_DOMAIN=""; CHOSEN=""

while [ $# -gt 0 ]; do
  case "$1" in
    -d|--domain) [ $# -ge 2 ] || die "Missing value for $1."; DOMAIN="$2"; shift 2 ;;
    -e|--email)  [ $# -ge 2 ] || die "Missing value for $1."; EMAIL="$2"; shift 2 ;;
    -l|--local)  [ $# -ge 2 ] || die "Missing value for $1."; LOCAL_PORT="$2"; shift 2 ;;
    --ca)        [ $# -ge 2 ] || die "Missing value for $1."; CA="$2"; shift 2 ;;
    --eab-kid)   [ $# -ge 2 ] || die "Missing value for $1."; EAB_KID="$2"; shift 2 ;;
    --eab-hmac)  [ $# -ge 2 ] || die "Missing value for $1."; EAB_HMAC="$2"; shift 2 ;;
    --replace)   [ $# -ge 2 ] || die "Missing value for $1."; REPLACE_DOMAIN="$2"; shift 2 ;;
    --update-email) [ $# -ge 2 ] || die "Missing value for $1."; EMAIL="$2"; ACTION="email"; shift 2 ;;
    --remove)    ACTION="remove"; shift ;;
    --auto)      AUTO=1; shift ;;
    --no-nginx-repo) NO_NGINX_REPO=1; shift ;;
    --no-build-openssl) NO_BUILD_OPENSSL=1; shift ;;
    --upgrade-os) UPGRADE_OS=1; shift ;;
    --yes-upgrade-os) YES_UPGRADE=1; shift ;;
    --after-upgrade) AFTER_UPGRADE=1; shift ;;
    --staging) STAGING=1; shift ;;
    --force) FORCE=1; shift ;;
    --overwrite-site) OVERWRITE=1; shift ;;
    --no-firewall) NO_FW=1; shift ;;
    --no-dryrun) NO_DRY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) die "Unknown option: $1 (see --help)" ;;
    *) DOMAIN="$1"; shift ;;
  esac
done

# Decide the action: install, remove, change email, or interactive menu.
# In --auto mode nothing may read from stdin: missing input is a hard error.
if [ "$ACTION" = "none" ]; then
  if [ -n "$DOMAIN" ]; then
    ACTION="install"
  elif [ "$AUTO" -eq 1 ]; then
    die "No domain given. Usage: bash install-site.sh --auto -d example.com"
  elif [ -t 0 ]; then
    interactive_menu
  else
    die "No domain given. Example: bash install-site.sh example.com"
  fi
fi
if [ "$ACTION" = "remove" ] && [ -z "$DOMAIN" ]; then
  if [ "$AUTO" -eq 1 ]; then
    die "For --remove, pass the domain: --remove example.com"
  fi
  [ -t 0 ] || die "For --remove, pass the domain: --remove example.com"
  choose_managed || die "No site found to remove."
  DOMAIN="$CHOSEN"
fi

if [ -n "$DOMAIN" ]; then
  DOMAIN=$(normalize_domain "$DOMAIN"); validate_domain "$DOMAIN"
fi
if [ -n "$REPLACE_DOMAIN" ]; then
  REPLACE_DOMAIN=$(normalize_domain "$REPLACE_DOMAIN"); validate_domain "$REPLACE_DOMAIN"
  [ "$REPLACE_DOMAIN" != "$DOMAIN" ] || die "Old and new domains must be different."
fi
if [ -n "$EMAIL" ]; then
  [[ "$EMAIL" =~ ^[^@\ ]+@[^@\ ]+\.[^@\ ]+$ ]] || die "Invalid email."
fi
if [ "$ACTION" = "email" ] && [ -z "$EMAIL" ]; then die "No email given."; fi
if [ -n "$LOCAL_PORT" ]; then
  if ! { [[ "$LOCAL_PORT" =~ ^[0-9]+$ ]] && [ "$LOCAL_PORT" -ge 1024 ] && [ "$LOCAL_PORT" -le 65535 ]; }; then
    die "--local port must be between 1024 and 65535."
  fi
fi

case "$ACTION" in
  email)  update_email "$EMAIL"; exit 0 ;;
  remove) remove_site "$DOMAIN"; exit 0 ;;
esac

case "$CA" in
  letsencrypt)
    ACME_URL=""
    CA_NAME="Let's Encrypt"; CA_MARK="letsencrypt.org" ;;
  google)
    if [ -z "$EAB_KID" ] || [ -z "$EAB_HMAC" ]; then
      die "For --ca google, pass --eab-kid and --eab-hmac (from Google Cloud Certificate Manager, Public CA)."
    fi
    if [ "$STAGING" -eq 1 ]; then ACME_URL="https://dv.acme-v02.test-api.pki.goog/directory"
    else ACME_URL="https://dv.acme-v02.api.pki.goog/directory"; fi
    CA_NAME="Google Trust Services"; CA_MARK="pki.goog" ;;
  *) die "--ca must be letsencrypt or google." ;;
esac

SITE_ROOT="/var/www/$DOMAIN"
ACME_ROOT="/var/www/letsencrypt"
NGINX_MAIN="/etc/nginx/nginx.conf"
NGINX_KEYRING="/usr/share/keyrings/nginx-archive-keyring.gpg"
NGINX_REPO_LIST="/etc/apt/sources.list.d/nginx.list"
CONF="/etc/nginx/sites-available/$DOMAIN"
LIVE="/etc/letsencrypt/live/$DOMAIN"
RENEW_CONF="/etc/letsencrypt/renewal/$DOMAIN.conf"
TLS_PORT="${LOCAL_PORT:-443}"

info "Starting install for domain: $DOMAIN"
if [ -n "$LOCAL_PORT" ]; then info "Local mode: nginx on 127.0.0.1:$LOCAL_PORT"; else info "Public mode: nginx on ports 80 and 443"; fi

# ============================ Prerequisites ==================================
export DEBIAN_FRONTEND=noninteractive

if [ "$AFTER_UPGRADE" -eq 1 ]; then
  info "Resuming the install after the OS upgrade"
  systemctl disable install-site-resume.service >/dev/null 2>&1 || true
elif [ "$UPGRADE_OS" -eq 1 ]; then
  os_upgrade_flow
fi

info "Installing prerequisites"
apt-get update -qq || warn "Package list update was incomplete; continuing."
apt-get install -y -qq nginx certbot curl dnsutils openssl ca-certificates iproute2 gnupg

if [ -z "$LOCAL_PORT" ] && [ "$NO_NGINX_REPO" -eq 0 ] && ! nginx_has_http3; then
  install_nginx_official || warn "Official nginx was not installed; HTTP/3 may stay disabled."
fi

# Check OpenSSL 3.5 and install it automatically if needed.
if ! openssl_has_mlkem || ! nginx -V 2>&1 | grep -qE 'OpenSSL 3\.[5-9]'; then
  if [ "$NO_BUILD_OPENSSL" -eq 0 ]; then
    install_openssl_pq || warn "Compiling OpenSSL 3.5 failed; post-quantum key exchange stays disabled."
  fi
fi

H3_AVAIL=0
if [ -z "$LOCAL_PORT" ]; then
  if nginx_has_http3; then
    H3_AVAIL=1
  else
    warn "This nginx has no HTTP/3 module; HTTP/3 stays disabled."
  fi
fi

NGINX_VER=$(nginx_version)
if ver_ge "$NGINX_VER" 1.25.1; then H2L=""; H2D="http2 on;"; else H2L=" http2"; H2D=""; fi

HAS_V6=0
if [ -f /proc/net/if_inet6 ] && [ "$(sysctl -n net.ipv6.conf.all.disable_ipv6 2>/dev/null || echo 1)" = "0" ]; then HAS_V6=1; fi

port_owner() { ss -H -ltnp "sport = :$1" 2>/dev/null | sed -n 's/.*users:(("\([^"]*\)".*/\1/p' | head -n1 || true; }
for p in 80 "$TLS_PORT"; do
  owner=$(port_owner "$p")
  if [ -n "$owner" ] && [ "$owner" != "nginx" ]; then
    die "Port $p is taken by '$owner'. Free it or (for TLS) use --local 8443."
  fi
done

rm -f /etc/nginx/sites-enabled/default
if [ -f /etc/nginx/conf.d/default.conf ] && grep -q 'server_name[[:space:]]*localhost' /etc/nginx/conf.d/default.conf; then
  rm -f /etc/nginx/conf.d/default.conf
fi
ensure_sites_include
rm -f /etc/nginx/conf.d/00-selfsteal.conf
printf 'server_tokens off;\n' > /etc/nginx/conf.d/00-server-tokens.conf
# Generous per-IP request limit: blunts floods, never blocks real readers.
printf 'limit_req_zone $binary_remote_addr zone=sitelimit:10m rate=30r/s;\n' > /etc/nginx/conf.d/00-rate-limit.conf

# ============================ Firewall =======================================
if [ "$NO_FW" -eq 0 ]; then
  TCP_PORTS=(80)
  if [ -z "$LOCAL_PORT" ]; then TCP_PORTS+=(443); fi
  UDP_PORTS=()
  if [ "$H3_AVAIL" -eq 1 ]; then UDP_PORTS+=(443); fi

  UFW_STATUS=$(ufw status 2>/dev/null || true)
  IPT_RULES=$(iptables -S INPUT 2>/dev/null || true)

  if command -v ufw >/dev/null 2>&1 && [[ "$UFW_STATUS" == *"Status: active"* ]]; then
    for p in "${TCP_PORTS[@]}"; do ufw allow "$p/tcp" >/dev/null; done
    for p in "${UDP_PORTS[@]}"; do ufw allow "$p/udp" >/dev/null; done
    ok "ufw: ports opened"
  elif command -v iptables >/dev/null 2>&1 && [[ -n "$IPT_RULES" ]] && [[ "$IPT_RULES" != *"-P INPUT ACCEPT"* ]]; then
    for p in "${TCP_PORTS[@]}"; do
      iptables -C INPUT -p tcp --dport "$p" -j ACCEPT 2>/dev/null || iptables -I INPUT -p tcp --dport "$p" -j ACCEPT
    done
    for p in "${UDP_PORTS[@]}"; do
      iptables -C INPUT -p udp --dport "$p" -j ACCEPT 2>/dev/null || iptables -I INPUT -p udp --dport "$p" -j ACCEPT
    done
    ok "iptables: ports opened"
  fi
fi

# ============================ DNS ============================================
proceed_or_abort() {
  warn "$1"
  if [ "$FORCE" -eq 1 ]; then return 0; fi
  if [ "$AUTO" -eq 1 ]; then
    die "Non-interactive mode (--auto): refusing to continue. Fix the problem or re-run with --force."
  fi
  if [ -t 0 ]; then
    read -r -p "Continue? [y/N] " ans
    [[ "$ans" =~ ^[Yy]$ ]] || die "Aborted."
  else
    die "Non-interactive run: fix the problem or re-run with --force."
  fi
}

info "Checking DNS"
SERVER_IP=$(curl -4 -fsS --max-time 8 https://api.ipify.org 2>/dev/null || curl -4 -fsS --max-time 8 https://ifconfig.me 2>/dev/null || true)
DOMAIN_IP=$(dig +short A "$DOMAIN" @1.1.1.1 | grep -E '^[0-9]+(\.[0-9]+){3}$' | head -n1 || true)
echo "    Server IP: ${SERVER_IP:-unknown} | Domain A record: ${DOMAIN_IP:-none}"
if [ -z "$DOMAIN_IP" ]; then
  proceed_or_abort "No A record found for $DOMAIN."
elif [ -n "$SERVER_IP" ] && [ "$SERVER_IP" != "$DOMAIN_IP" ]; then
  proceed_or_abort "The A record does not point to this server. If you use Cloudflare, turn the proxy off (DNS only)."
fi
DOMAIN_IP6=$(dig +short AAAA "$DOMAIN" @1.1.1.1 | grep -E '^[0-9a-f:]+$' | head -n1 || true)
if [ -n "$DOMAIN_IP6" ]; then
  SERVER_IP6=$(curl -6 -fsS --max-time 6 https://api6.ipify.org 2>/dev/null || true)
  if [ "${SERVER_IP6,,}" != "${DOMAIN_IP6,,}" ]; then
    proceed_or_abort "The domain has an AAAA record ($DOMAIN_IP6) that does not point to this server; remove it."
  fi
fi

# ============================ Replace old domain, avoid clashes ==============
if [ -n "$REPLACE_DOMAIN" ]; then
  remove_site "$REPLACE_DOMAIN"
fi
disable_other_managed "$DOMAIN"

# ============================ Build the website ==============================
mkdir -p "$ACME_ROOT"
if [ ! -f "$SITE_ROOT/index.html" ] || [ "$OVERWRITE" -eq 1 ]; then
  write_site
else
  warn "The site already exists; its content was left untouched."
fi

# ============================ Get the SSL certificate ========================
rm -f /etc/letsencrypt/renewal-hooks/pre/stop-nginx.sh /etc/letsencrypt/renewal-hooks/post/start-nginx.sh

NEED_CERT=1; FORCE_RENEW=0
if [ -s "$LIVE/fullchain.pem" ] && openssl x509 -checkend 2592000 -noout -in "$LIVE/fullchain.pem" >/dev/null 2>&1; then
  if grep -qs '^authenticator = webroot' "$RENEW_CONF" && grep -qs "$CA_MARK" "$RENEW_CONF"; then
    NEED_CERT=0; ok "A valid certificate already exists"
  else
    FORCE_RENEW=1; warn "The existing certificate was issued with different settings; it will be reissued."
  fi
fi

if [ "$NEED_CERT" -eq 1 ]; then
  info "Getting an SSL certificate from $CA_NAME"
  HTTP_ONLY_CONF
  ln -sf "$CONF" "/etc/nginx/sites-enabled/$DOMAIN"
  nginx -t || die "The initial nginx config has errors."
  systemctl enable --now nginx >/dev/null 2>&1
  systemctl reload nginx

  CB=(certbot certonly --webroot -w "$ACME_ROOT" -d "$DOMAIN" --non-interactive --agree-tos --keep-until-expiring)
  if [ -n "$EMAIL" ]; then CB+=(--email "$EMAIL"); else CB+=(--register-unsafely-without-email); fi
  if [ "$CA" = google ]; then
    CB+=(--server "$ACME_URL" --eab-kid "$EAB_KID" --eab-hmac-key "$EAB_HMAC")
  elif [ "$STAGING" -eq 1 ]; then
    CB+=(--staging); warn "This is a staging certificate."
  fi
  if [ "$FORCE_RENEW" -eq 1 ]; then CB+=(--force-renewal); fi

  CERT_OK=0
  for i in 1 2 3; do
    if "${CB[@]}"; then CERT_OK=1; break; fi
    warn "Attempt $i failed; retrying in 8 seconds..."; sleep 8
  done
  if [ "$CERT_OK" -ne 1 ] || [ ! -s "$LIVE/fullchain.pem" ]; then
    die "Getting the SSL certificate failed. Check the A record, that port 80 is open, and the EAB settings (if using Google)."
  fi
fi

# ============================ Final nginx config =============================
# Try features one by one and drop the ones nginx rejects (same graceful
# fallback as before, now also for OCSP stapling). The attempt counter stops
# the loop if writing the config itself keeps failing.
info "Writing the final nginx config"
PQ_ON=1; H3_ON=$H3_AVAIL; OCSP_ON=1
ln -sf "$CONF" "/etc/nginx/sites-enabled/$DOMAIN"

attempts=0
until write_nginx_conf "$PQ_ON" "$H3_ON" "$OCSP_ON" && nginx -t >/tmp/nginx-test.log 2>&1; do
  attempts=$((attempts + 1))
  if [ "$attempts" -ge 4 ]; then
    cat /tmp/nginx-test.log >&2
    die "nginx config is invalid."
  fi
  if [ "$PQ_ON" -eq 1 ]; then
    warn "Config with X25519MLKEM768 was rejected; continuing without it."
    PQ_ON=0
  elif [ "$H3_ON" -eq 1 ]; then
    warn "Config with HTTP/3 was rejected; continuing without it."
    H3_ON=0
  elif [ "$OCSP_ON" -eq 1 ]; then
    warn "Config with OCSP stapling was rejected; continuing without it."
    OCSP_ON=0
  else
    cat /tmp/nginx-test.log >&2
    die "nginx config is invalid."
  fi
done
rm -f /tmp/nginx-test.log /tmp/nginx-check.log
PQ_OK=$PQ_ON; H3_OK=$H3_ON; OCSP_OK=$OCSP_ON

systemctl enable --now nginx >/dev/null 2>&1
systemctl reload nginx
ok "nginx is ready"

write_security
chown -R www-data:www-data "$SITE_ROOT" "$ACME_ROOT"
find "$SITE_ROOT" -type d -exec chmod 755 {} +
find "$SITE_ROOT" -type f -exec chmod 644 {} +

# ============================ Automatic renewal ==============================
mkdir -p /etc/letsencrypt/renewal-hooks/deploy
cat > /etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh <<'EOF'
#!/bin/sh
if nginx -t >/dev/null 2>&1; then systemctl reload nginx; fi
EOF
chmod +x /etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh
systemctl enable --now certbot.timer >/dev/null 2>&1 || true

if [ "$NO_DRY" -eq 0 ] && [ "$STAGING" -eq 0 ]; then
  info "Testing automatic renewal (dry-run, 120s timeout)"
  # The dry-run used to run without a timeout and could hang forever.
  if ! timeout 120 certbot renew --cert-name "$DOMAIN" --dry-run --no-random-sleep-on-renew >/dev/null 2>&1; then
    warn "Renewal dry-run did not succeed (this is only a test; the real certificate is installed). Log: /var/log/letsencrypt/letsencrypt.log"
  fi
fi

# ============================ Automatic service check ========================
info "Verifying the service"
if [ -n "$LOCAL_PORT" ]; then
  TEST_HOST="127.0.0.1"; TEST_PORT="$LOCAL_PORT"
else
  TEST_HOST="${SERVER_IP:-127.0.0.1}"; TEST_PORT="443"
fi
BASE_URL="https://$DOMAIN:$TEST_PORT"
RESOLVE=(--resolve "$DOMAIN:$TEST_PORT:$TEST_HOST")

TLS_OUT=$(echo | timeout 10 openssl s_client -connect "$TEST_HOST:$TEST_PORT" -servername "$DOMAIN" -tls1_3 2>/dev/null || true)
ISSUER=$(echo | timeout 10 openssl s_client -connect "$TEST_HOST:$TEST_PORT" -servername "$DOMAIN" 2>/dev/null | openssl x509 -noout -issuer 2>/dev/null || true)
H2_VER=$(curl -s --max-time 15 "${RESOLVE[@]}" -o /dev/null -w '%{http_version}' "$BASE_URL/" 2>/dev/null || true)
HDRS=$(curl -sI --max-time 15 "${RESOLVE[@]}" "$BASE_URL/" 2>/dev/null || true)
ALT_SVC=$(printf '%s\n' "$HDRS" | grep -i '^alt-svc' || true)
SEC_CODE=$(curl -s --max-time 15 "${RESOLVE[@]}" -o /dev/null -w '%{http_code}' "$BASE_URL/security" 2>/dev/null || true)

H3_REAL=""
if [ -z "$LOCAL_PORT" ]; then
  CURL_FEATURES=$(curl -V 2>/dev/null || true)
  if [[ "$CURL_FEATURES" == *HTTP3* ]]; then
    H3_REAL=$(curl -s --max-time 15 --http3-only "${RESOLVE[@]}" -o /dev/null -w '%{http_version}' "$BASE_URL/" 2>/dev/null || true)
  fi
fi

TLS13=0; if [[ "$TLS_OUT" == *"TLSv1.3"* ]]; then TLS13=1; fi
H2OK=0; if [ "$H2_VER" = "2" ]; then H2OK=1; fi
CERTOK=0; if [[ "$ISSUER" == *"$CA_NAME"* ]]; then CERTOK=1; fi
ADV=0; if [[ "$ALT_SVC" == *'h3=":443"'* ]]; then ADV=1; fi
H3R=0; if [ "$H3_REAL" = "3" ]; then H3R=1; fi
SECOK=0; if [ "$SEC_CODE" = "200" ]; then SECOK=1; fi

show_check() {
  if [ "$1" -eq 1 ]; then echo " ${G}✔${N} $2"; else echo " ${R}✘${N} $2"; fi
}

echo
show_check "$TLS13" "TLS 1.3"
show_check "$H2OK" "HTTP/2 (response version: ${H2_VER:-unknown})"
show_check "$CERTOK" "Valid certificate from $CA_NAME"
show_check "$ADV" "HTTP/3 announced in Alt-Svc"
if [ -n "$LOCAL_PORT" ]; then
  echo " — HTTP/3 is disabled in local mode"
elif [ -n "$H3_REAL" ]; then
  show_check "$H3R" "Real HTTP/3 test with curl (response version: $H3_REAL)"
else
  echo " — this system's curl has no HTTP/3; real test skipped"
fi
show_check "$SECOK" "Security page /security (HTTP code: ${SEC_CODE:-unknown})"
echo

if [ "$ADV" -eq 1 ] && [ "$H3R" -eq 0 ] && [ -z "$LOCAL_PORT" ]; then
  warn "If HTTP/3 does not work from the internet, open UDP 443 in the cloud firewall or server panel."
fi

# ============================ Cleanup after upgrade ==========================
if [ "$AFTER_UPGRADE" -eq 1 ]; then
  rm -f "$RESUME_UNIT" "$OS_RUNNER"
  systemctl daemon-reload || true
  ok "Resume after the OS upgrade finished"
fi

# ============================ Summary ========================================
mark() { if [ "$1" -eq 1 ]; then echo "✔"; else echo "✘"; fi; }
pq_txt="✘"; if [ "$PQ_OK" -eq 1 ]; then pq_txt="✔"; fi
ocsp_txt="✘"; if [ "$OCSP_OK" -eq 1 ]; then ocsp_txt="✔"; fi
h3_line="✘"; if [ "$ADV" -eq 1 ]; then h3_line="✔ (announced)"; fi
if [ -n "$H3_REAL" ] && [ "$H3R" -eq 1 ]; then h3_line="✔ (real test passed)"; fi

cat <<EOF

${G}==============================================================${N}
 ✅ Install finished  →  https://$DOMAIN
${G}==============================================================${N}
 nginx              : $(nginx_version)
 OpenSSL            : $(openssl version | awk '{print $2}')
 TLS 1.3            : $(mark "$TLS13")
 HTTP/2             : $(mark "$H2OK")
 X25519MLKEM768     : $pq_txt
 OCSP stapling      : $ocsp_txt
 Rate limiting      : ✔ (30 req/s per IP, burst 60)
 HTTP/3 (QUIC)      : $h3_line
 Certificate        : $CA_NAME ($(mark "$CERTOK"))
 Status page        : https://$DOMAIN/security
EOF

# The Xray Reality block is only a template. Print it only when Xray is
# actually installed; otherwise say so in one line (v8 printed it always,
# with a random shortId and a "<private key>" placeholder, even though
# this script never installs Xray).
if systemctl is-active --quiet xray 2>/dev/null || [ -x /usr/local/bin/xray ] || [ -x /usr/bin/xray ]; then
  SHORT_ID=$(openssl rand -hex 8)
  cat <<EOF

 Xray Reality settings (Xray detected on this server):

   "realitySettings": {
     "show": false,
     "dest": "127.0.0.1:$TLS_PORT",
     "xver": 0,
     "serverNames": ["$DOMAIN"],
     "privateKey": "<private key>",
     "shortIds": ["$SHORT_ID"]
   }

 Client: SNI = $DOMAIN | fingerprint = chrome | flow = xtls-rprx-vision
EOF
else
  echo
  echo " Xray Reality     : not installed — optional template only; install and configure Xray separately if you need it."
fi
