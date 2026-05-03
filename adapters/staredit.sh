get_board_name() {
  board_id="$1"

  url="$(get_board_page_url "$board_id" 1)"
  html="$(fetch "$url")"

  name="$(echo "$html" \
    | tr '\n' ' ' \
    | LC_ALL=C sed -nE 's/.*<div class="titleBox">[[:space:]]*<[^>]+>[[:space:]]*([^<]+).*/\1/p' \
    | head -1 \
    | LC_ALL=C sed -E 's/^[[:space:]]+|[[:space:]]+$//')"

  [ -z "$name" ] && name="Board-$board_id"

  echo "$name" | decode_html
}

get_thread_title() {
  html="$1"
  thread_id="$2"

  title="$(echo "$html" \
    | tr '\n' ' ' \
    | LC_ALL=C grep -oE '<div class="titleBox">[[:space:]]*<[^>]+>[[:space:]]*[^<]+' \
    | head -1 \
    | LC_ALL=C sed -E 's#.*<div class="titleBox">[[:space:]]*<[^>]+>[[:space:]]*##' \
    | LC_ALL=C sed -E 's/^[[:space:]]+|[[:space:]]+$//')"

  [ -z "$title" ] && title="Thread-$thread_id"

  echo "$title" | decode_html
}

get_board_page_url() {
  board_id="$1"
  page="$2"

  if [ "$page" -eq 1 ]; then
    echo "$BASE_URL/forum/$board_id/"
  else
    echo "$BASE_URL/forum/$board_id/$((page-1))/"
  fi
}

parse_threads() {
  tr '\n' ' ' \
  | grep -oE '<a href="/topic/[0-9]+/last/[^"]*"[^>]*>[[:space:]]*[^<]+' \
  | while read -r match; do

      thread_id="$(echo "$match" \
        | grep -oE '/topic/[0-9]+' \
        | grep -oE '[0-9]+')"

      last_tag="$(echo "$match" \
        | sed -E 's#.*>##' \
        | sed -E 's/^[[:space:]]+|[[:space:]]+$//')"

      echo "$thread_id|$last_tag"

  done
}

get_thread_page_url() {
  thread_id="$1"
  page="$2"

  if [ "$page" -eq 1 ]; then
    echo "$BASE_URL/topic/$thread_id/"
  else
    echo "$BASE_URL/topic/$thread_id/$((page-1))/"
  fi
}

parse_board_total_pages() {
  max="$(grep -Eo '/forum/[0-9]+/[0-9]+/' \
    | sed -E 's#.*/([0-9]+)/$#\1#' \
    | sort -n \
    | tail -1)"

  echo "${max:-0}" | awk '{print $1 + 1}'
}

parse_thread_total_pages() {
  grep -Eo '/topic/[0-9]+/[0-9]+/' \
  | sed -E 's#.*/([0-9]+)/$#\1#' \
  | sort -n \
  | tail -1 \
  | awk '{print $1 + 1}' \
  || true
}

parse_attachments() {
  LC_ALL=C awk '
    # Detect post start
    match($0, /id="post_id_([0-9]+)"/, m) {
      post_id = m[1]
    }

    # Detect attachment
    match($0, /href="(https:\/\/staredit\.net\/\?downloadAttachment=[0-9]+&key=[0-9]+)"/, u) {
      url = u[1]

      # Extract filename
      if (match($0, />([^<]+)<\/a>/, f)) {
        filename = f[1]

        # sanitize filename
        gsub(/^[ \t]+|[ \t]+$/, "", filename)
        gsub(/\//, "-", filename)
        gsub(/[<>:"\\|?*]/, "_", filename)

        if (post_id != "") {
          print url "|" post_id "-" filename
        }
      }
    }
  '
}

parse_poll() {
  local html="$1"
  local poll_data question total_votes options_json

  poll_data="$(printf '%s' "$html" | LC_ALL=C awk '
    /class="poll_question"/ {
      if (match($0, /class="poll_question">([^<]+)</, m))
        question = m[1]
    }
    /Poll has/ {
      if (match($0, /Poll has <span[^>]*>([0-9]+)<\/span> votes/, m))
        total_votes = m[1] + 0
    }
    # Flush BEFORE starting next row: </tr> and <tr> can share a line
    /<\/tr>/ {
      if (in_row) {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", cur_answer)
        if (cur_answer != "") print cur_answer "\x01" cur_votes "\x01" cur_pct
        in_row = 0
      }
    }
    /class="pol_tr"/ && !/pol_tr_header/ {
      in_row = 1; td_count = 0
      cur_answer = ""; cur_votes = 0; cur_pct = ""
      collecting = 0
    }
    in_row && collecting {
      if (/<\/td>/) {
        collecting = 0
      } else {
        line = $0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
        if (line != "") cur_answer = cur_answer line
      }
      next
    }
    in_row && /class="pol_td"/ {
      td_count++
      if (td_count == 1) {
        if (match($0, /width:200px;">([^<]*)<\/td>/, m)) {
          cur_answer = m[1]
        } else if (match($0, /width:200px;">(.*)$/, m)) {
          cur_answer = m[1]; collecting = 1
        }
      } else if (td_count == 2) {
        if (match($0, /width:25px;">([0-9]+)<\/td>/, m))
          cur_votes = m[1] + 0
      } else if (td_count == 4) {
        if (match($0, /width:25px;">([0-9]+%)<\/td>/, m))
          cur_pct = m[1]
      }
    }
    END {
      if (question != "") print "METADATA\x01" question "\x01" total_votes
    }
  ')"

  question="$(printf '%s' "$poll_data" | grep '^METADATA' | cut -d$'\x01' -f2)"
  [ -z "$question" ] && { echo "null"; return; }
  total_votes="$(printf '%s' "$poll_data" | grep '^METADATA' | cut -d$'\x01' -f3)"

  options_json="$(printf '%s' "$poll_data" | grep -v '^METADATA' | \
    while IFS=$'\x01' read -r answer votes pct; do
      jq -n --arg a "$answer" --argjson v "${votes:-0}" --arg p "$pct" \
        '{answer:$a, votes:$v, percentage:$p}'
    done | jq -s '.')"

  jq -n \
    --arg    q    "$question"         \
    --argjson tv  "${total_votes:-0}" \
    --argjson opts "$options_json"    \
    '{question:$q, total_votes:$tv, options:$opts}'
}

# Per-post Markdown fixups applied before pandoc.
# Add a case arm for each post ID that needs special treatment;
# the default arm is a no-op pass-through.
staredit_pre_markdown_fixes() {
  local post_id="$1"
  case "$post_id" in
    159398)
      sed 's|<br /><b><u>Executive Board<sup>1</sup></b></u>|<br /><h2>Executive Board<sup>1</sup></h2>|g'
    ;;
    162611)
      sed 's|Columnist: <u>Quote of the Week - Starcraft Jibberjabber from Around the Net</u>.|Columnist: <em>Quote of the Week - Starcraft Jibberjabber from Around the Net</em>.|g'
    ;;
    83399|83460)
      sed "s|<u><b><span style='font-size:18px'>Things To Know:</span></b></u>|<b><span style='font-size:18px'>Things To Know:</span></b>|g"
    ;;
    218341)
      sed "s|<div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='color:#CE091D'><span style='font-size:18px'><span style='font-family:Impact'>SOLVED!</span></span></span></div>|<i><b>SOLVED!</b></i>|g"
    ;;
    58409|59034)
      sed "s|<u>Testing begins... </u>|<b>Testing begins... </b>|g"
    ;;
    51746|51755|51767)
      sed -e 's|&#183; *Conditions*<br />|<h2>Conditions</h2>|g' \
          -e 's|&#183; *Actions<br />|<h2>Actions</h2>|g'
    ;;
    51833)
      sed -e "s|<div style='float:left'>||g" \
          -e "s|</div><br /></span><br /><br /><br /><br />My problem is...|<br /></span><br /><br /><br /><br />My problem is...|g"
    ;;
    231176)
      sed -e "s|<span style='color:#222222'>\.</span><br /><div class=\"encase\"><div style='margin-left:auto;margin-right:auto; text-align:center;'><img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/TS_banner_alpha.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(268288045)\" id=\"image_clickable_268288045\" class=\"image_clickable\"></div><br /><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='color:#DFA51C'><span style='font-size:16px'>It[^s]*s Never Too Late</span></span></div><br /><br /></div><br /><br /><span style='color:#DFA51C'><u><b>So what the hell happened?</b></u><br /><span style='font-size:6px'>[^<]*</span></span>|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/TS_banner_alpha.jpg\" /><h1>It's Never Too Late</h1><h2>So what the hell happened?</h2>|" \
          -e "s|Temple Siege has been losing popularity among many[^ ]* players require more,|Temple Siege has been losing popularity among many - players require more,|" \
          -e "s|<div style='margin-left:auto;margin-right:auto; text-align:center;'><div class=\"collapse\" style=\"cursor:pointer;\" onclick=\"javascript:showhidext('col_box_556859803')\">The Shots<span class=\"right rightenend\"><img class=\"col_icon_small\" id=\"col_icon_col_box_556859803\" src='http://www.staredit.net/skins/1/images/expand.png'></span></div><div class=\"collapse_content\" name=\"col_hidden\" style=\"display:none;\" id=\"col_box_556859803\">|<h2>The Shots</h2>|" \
          -e "s|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Rine1.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(239550417)\" id=\"image_clickable_239550417\" class=\"image_clickable\"> <img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Sin1.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(295830634)\" id=\"image_clickable_295830634\" class=\"image_clickable\"><br />Assault with Grenade Launcher <sub><span style='color:#222222'><span style='font-size:6px'>. . . . . . . . . . . . . . . . .</span></span></sub> Assassin using Evasion <sub><span style='color:#222222'><span style='font-size:6px'> . . . . . . .</span></span></sub>|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Rine1.jpg\" /><br />Assault with Grenade Launcher<br /><br /><img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Sin1.jpg\" /><br />Assassin using Evasion<br />|" \
          -e "s|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/war1.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(532856623)\" id=\"image_clickable_532856623\" class=\"image_clickable\"> <img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/war2.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(849351436)\" id=\"image_clickable_849351436\" class=\"image_clickable\"><br />Warrior L1b and L1c|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/war1.jpg\" /><br />Warrior L1b<br /><br /><img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/war2.jpg\" /><br />Warrior L1c<br />|" \
          -e "s|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Lm1.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(404837150)\" id=\"image_clickable_404837150\" class=\"image_clickable\"> <img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/MechL4.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(209399585)\" id=\"image_clickable_209399585\" class=\"image_clickable\"><br />Light Mage&#039;s new Energy Surge <sub><span style='color:#222222'><span style='font-size:6px'>. . . . . . . . . . . . . . . . . .</span></span></sub> Mech Goliath Form L4 <sub><span style='color:#222222'><span style='font-size:6px'> . . . . . . . .</span></span></sub>|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Lm1.jpg\" /><br />Light Mage's new Energy Surge<br /><br /><img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/MechL4.jpg\" /><br />Mech Goliath Form L4<br />|" \
          -e "s|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/arch1.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(849132050)\" id=\"image_clickable_849132050\" class=\"image_clickable\"> <img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/arch2.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(809940180)\" id=\"image_clickable_809940180\" class=\"image_clickable\"><br />Archer&#039;s passive spore colony abilities and Archer&#039;s L4|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/arch1.jpg\" /><br />Archer's passive spore colony abilities<br /><br /><img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/arch2.jpg\" /><br />Archer's L4<br />|" \
          -e "s|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/dm1.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(299258028)\" id=\"image_clickable_299258028\" class=\"image_clickable\"> <img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/eng1.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(159730970)\" id=\"image_clickable_159730970\" class=\"image_clickable\"><br /><sub><span style='color:#222222'><span style='font-size:6px'>.</span></span></sub> Dark Mage&#039;s Mind Control teleport <sub><span style='color:#222222'><span style='font-size:6px'>. . .</span></span></sub> Engineer entering the Armored Tank|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/dm1.jpg\" /><br />Dark Mage's Mind Control teleport<br /><br /><img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/eng1.jpg\" /><br />Engineer entering the Armored Tank<br />|" \
          -e "s|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Med1.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(169041538)\" id=\"image_clickable_169041538\" class=\"image_clickable\"> <img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Med2.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(168817381)\" id=\"image_clickable_168817381\" class=\"image_clickable\"><br />Medic L1b and Medic L1c|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Med1.jpg\" /><br />Medic L1b<br /><br /><img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Med2.jpg\" /><br />Medic L1c<br />|" \
          -e "s|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Psi3.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(836549849)\" id=\"image_clickable_836549849\" class=\"image_clickable\"> <img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Psi1.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(112912885)\" id=\"image_clickable_112912885\" class=\"image_clickable\"><img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Psi2.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(652245857)\" id=\"image_clickable_652245857\" class=\"image_clickable\"><br />Psion&#039;s Scout-firing L1b <sub><span style='color:#222222'><span style='font-size:6px'>. . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . .. . . . . . . . . . . .</span></span></sub> Psion&#039;s Gravity Flux <sub><span style='color:#222222'><span style='font-size:6px'>. . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . .</span></span></sub>|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Psi3.jpg\" /><br />Psion's Scout-firing L1b<br /><br /><img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Psi1.jpg\" /><br />Psion's Gravity Flux<br /><br /><img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Psi2.jpg\" /><br />Psion's Gravity Flux<br />|" \
          -e "s|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/sum1.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(517674156)\" id=\"image_clickable_517674156\" class=\"image_clickable\"><img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/sum2.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(621760036)\" id=\"image_clickable_621760036\" class=\"image_clickable\"><img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/sum5.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(315097892)\" id=\"image_clickable_315097892\" class=\"image_clickable\"><br />Summoner&#039;s burrow recalling ability|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/sum1.jpg\" /><br />Summoner's burrow recalling ability<br /><br /><img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/sum2.jpg\" /><br />Summoner's burrow recalling ability<br /><br /><img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/sum5.jpg\" /><br />Summoner's burrow recalling ability<br />|" \
          -e "s|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Mut1.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(306794730)\" id=\"image_clickable_306794730\" class=\"image_clickable\"><br />Mutant sprinting with Adrenaline Rush|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/Mut1.jpg\" /><br />Mutant sprinting with Adrenaline Rush<br />|" \
          -e "s|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/info.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(293702446)\" id=\"image_clickable_293702446\" class=\"image_clickable\"><br />Press the \[ESC\] key during the start to display info|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/info.jpg\" /><br />Press the [ESC] key during the start to display info<br />|" \
          -e "s|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/spell_list.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(708031771)\" id=\"image_clickable_708031771\" class=\"image_clickable\"><br />Press \[ESC\] during the game to display the spell list|<img src=\"http://i274.photobucket.com/albums/jj243/FlashBeer/SC/spell_list.jpg\" /><br />Press [ESC] during the game to display the spell list<br />|" \
          -e "s|</div></div><br /><div class=\"encase\"><br /><span style='color:#DFA51C'><u><b>The Changes</b></u><br /><span style='font-size:6px'>[^<]*</span></span><br />|<h2>The Changes</h2>|" \
          -e "s|</div><div class=\"encase\"><br /><span style='color:#DFA51C'><b><u>Assault</u>:</b></span>|<h3>Assault</h3>|" \
          -e "s|</div><div class=\"encase\"><br /><span style='color:#DFA51C'><b><u>Volt</u>:</b></span>|<h3>Volt</h3>|" \
          -e "s|</div><div class=\"encase\"><br /><span style='color:#DFA51C'><b><u>Warrior</u>:</b></span>|<h3>Warrior</h3>|" \
          -e "s|</div><div class=\"encase\"><br /><span style='color:#DFA51C'><b><u>Phantom</u>:</b></span>|<h3>Phantom</h3>|" \
          -e "s|</div><div class=\"encase\"><br /><span style='color:#DFA51C'><b><u>Archer</u>:</b></span>|<h3>Archer</h3>|" \
          -e "s|</div><div class=\"encase\"><br /><span style='color:#DFA51C'><b><u>Medic</u>:</b></span>|<h3>Medic</h3>|" \
          -e "s|</div><div class=\"encase\"><br /><span style='color:#DFA51C'><b><u>Assassin</u>:</b></span>|<h3>Assassin</h3>|" \
          -e "s|</div><div class=\"encase\"><br /><span style='color:#DFA51C'><b><u>Dark Mage</u>:</b></span>|<h3>Dark Mage</h3>|" \
          -e "s|</div><div class=\"encase\"><br /><span style='color:#DFA51C'><b><u>Mech</u>:</b></span>|<h3>Mech</h3>|" \
          -e "s|</div><div class=\"encase\"><br /><span style='color:#DFA51C'><b><u>Engineer</u>:</b></span>|<h3>Engineer</h3>|" \
          -e "s|</div><div class=\"encase\"><br /><span style='color:#DFA51C'><b><u>Light Mage</u>:</b></span>|<h3>Light Mage</h3>|" \
          -e "s|</div><div class=\"encase\"><br /><span style='color:#DFA51C'><b><u>Summoner</u>:</b></span>|<h3>Summoner</h3>|" \
          -e "s|</div><div class=\"encase\"><br /><span style='color:#DFA51C'><b><u>Psion</u>:</b></span>|<h3>Psion</h3>|" \
          -e "s|</div><div class=\"encase\"><br />And of course[^<]*<br /><span style='color:#DFA51C'><b><u>Mutant</u>:</b></span>|<br /><br />And of course...<h3>Mutant</h3>|" \
          -e "s|<br /></div><br /><b>Innovations by:</b>|<br />\n<hr />\n<b>Innovations by:</b>|" \
          -e "s|’|'|g" \
          -e "s|‘|'|g" \
          -e 's|“|"|g' \
          -e 's|”|"|g' \
          -e "s|–|-|g" \
          -e "s|—|-|g" \
          -e "s|…|...|g" \
          -e "s|<span style='font-size:6px'>¯*</span>||g"
    ;;
    251477)
      sed -e "s|<span style='font-size:14px'><span style='color:#EBEE80'><div style='float:right'>The RPG.</span></span></div></span>|The RPG.|"
    ;;
    293276)
      sed -e "s|<div class=\"encase\"><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='font-size:22px'><span style='color:#DD091D'><span style='font-family:Courier'><b><u>The Worm</u></b></span></span></span></div><br /><br /><span style='font-size:16px'><i>|<h1>The Worm</h1>|" \
          -e "s|antiviral software!</i></span>|antiviral software!|"
    ;;
    297066)
      sed -e "s|<div class=\"encase\"><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='font-size:22px'><span style='color:#FFFF'><span style='font-family:Courier'><b><u>State Wars</u></b></span></span></span></div><br /><br /><span style='font-size:16px'><i>|<h1>State Wars</h1>|" \
          -e "s|but it has gameplay!</i></span>|but it has gameplay!|"
    ;;
    301754)
      sed -e "s|’|'|g" \
          -e "s|<div class=\"encase\"><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='font-size:6px'><span style='color:#000000'>it&#039;s time for<br /><img src=\"http://i55.tinypic.com/x4kvtt.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(411886553)\" id=\"image_clickable_411886553\" class=\"image_clickable\"><br />ultimate aos!</span></span></div></div>|it's time for<br /><img src=\"http://i55.tinypic.com/x4kvtt.jpg\" /><br />ultimate aos!|" \
          -e "s|<div class=\"encase\"><span style='font-size:22px'>GENERAL</span><br /><br /><span style='font-size:12px'><span style='color:#00cc66'>Another <u>AoS</u> map. Why, you ask? Because my previous maps had good potential but lacked some vital elements. This map will be my <u>ultimate achievement</u>. My main focus is re-playability, which means <u>total customized control</u> over hero development. Read on.</span></span></div>|<h1>GENERAL</h1>Another <b>AoS</b> map. Why, you ask? Because my previous maps had good potential but lacked some vital elements. This map will be my <b>ultimate achievement</b>. My main focus is re-playability, which means <b>total customized control</b> over hero development. Read on.|" \
          -e "s|<div class=\"encase\"><span style='font-size:22px'>HERO DESIGN &amp; CUSTOMIZATION</span><br /><br /><span style='font-size:12px'><span style='color:#00cc66'>|<h2>HERO DESIGN AND CUSTOMIZATION</h2>|" \
          -e "s|<u>Hero attributes:</u><br />|<h3>Hero attributes</h3>|" \
          -e "s|<span style='color:#0099ff'>Energy:</span><span style='color:#00cc66'> Increases mana by +50 and mana regeneration by +25&#37;.</span><br /><span style='color:#0099ff'>Knowledge:</span><span style='color:#00cc66'> Increases gold by +2</span> (<span style='color:#00cc66'>(for each kill</span>) <span style='color:#00cc66'>and xp by +5&#37;.</span><br /><span style='color:#0099ff'>Intelligence:</span><span style='color:#00cc66'> Improves duration of spells by +6&#37;.</span><br /><span style='color:#0099ff'>Strength:</span><span style='color:#00cc66'> Fortifies magical defenses by +10&#37;</span> (<span style='color:#00cc66'>reduces duration of stuns/other effects and lowers impact of enemy magical damage</span>)<span style='color:#00cc66'>.|<b>Energy:</b> Increases mana by +50 and mana regeneration by +25%.<br /><b>Knowledge:</b> Increases gold by +2 (for each kill) and xp by +5%.<br /><b>Intelligence:</b> Improves duration of spells by +6%.<br /><b>Strength:</b> Fortifies magical defenses by +10% (reduces duration of stuns/other effects and lowers impact of enemy magical damage).|" \
          -e "s|<u>Suggested styles of game-play:</u><br />|<h3>Suggested styles of game-play:</h3>|" \
          -e "s|<span style='color:#0099ff'>Spammer:</span><span style='color:#00cc66'> Choose a magical-attack hero. Upgrade </span><span style='color:#0099ff'>energy</span><span style='color:#00cc66'> and magical damage, whilst spamming magical attacks on rival heroes </span> (<span style='color:#00cc66'>forcing them to retreat to heal at base</span>) <span style='color:#00cc66'>.</span><br /><span style='color:#0099ff'>Xp Builder:</span><span style='color:#00cc66'> Choose a hero with good physical damage. Upgrade weapons and </span><span style='color:#0099ff'>knowledge</span><span style='color:#00cc66'> and out-level your opponents.</span><br /><span style='color:#0099ff'>Tower Killer:</span><span style='color:#00cc66'> Choose any hero. Upgrade armor and attack computer units from their spawn area, allowing allied computer units to destroy towers.</span><br /><span style='color:#0099ff'>Stun &amp; Damage Combo:</span><span style='color:#00cc66'> Between you and your ally, choose a physical damage hero and a stun hero. The stun hero upgrades </span><span style='color:#0099ff'>intelligence</span> (<span style='color:#00cc66'>makes stuns last longer</span>)<span style='color:#00cc66'> whilst the player with good physical damage upgrades weapons. Attack a rival hero together to kill.</span></span></div>|<b>Spammer:</b> Choose a magical-attack hero. Upgrade <b>energy</b> and magical damage, whilst spamming magical attacks on rival heroes (forcing them to retreat to heal at base).<br /><b>Xp Builder:</b> Choose a hero with good physical damage. Upgrade weapons and <b>knowledge</b> and out-level your opponents.<br /><b>Tower Killer:</b> Choose any hero. Upgrade armor and attack computer units from their spawn area, allowing allied computer units to destroy towers.<br /><b>Stun and Damage Combo:</b> Between you and your ally, choose a physical damage hero and a stun hero. The stun hero upgrades <b>intelligence</b> (makes stuns last longer) whilst the player with good physical damage upgrades weapons. Attack a rival hero together to kill.|" \
          -e "s|<div class=\"encase\"><span style='font-size:22px'>HEROES</span><br /><br /><u>Note:</u><br /><span style='font-size:12px'><span style='color:#00cc66'>|<h2>HEROES</h2>\n<b>Note:</b><br />|" \
          -e "s|\[collapse \([^]]*\)\]<br /><img src=\"\([^\"]*\)\"[^>]*><br /><br /><span style='font-size:12px'><u>Active spells:</u>|<h3>\1</h3>\n<img src=\"\2\" />\n<h4>Active spells</h4>\n<ol>|g" \
          -e "s|</span></span>\[/collapse\]</div>|</span><br />\n</ol>|g" \
          -e "s|</span></span>\[/collapse\]<br />|</ol>\n|g" \
          -e "s|<u>Passive spells:</u>|</ol>\n\n<h4>Passive spells</h4>\n<ol>|g" \
      | perl -0pe 's{(?:</span>)?<br /><span style='\''color:#0099ff'\''>\s*\(([0-9]+)\)\s*([^<]*?)\s*:\s*</span><span style='\''color:#00cc66'\''>\s*(.*?)(?=</span>(?:</span>)?(?:\[/collapse\])?<br />)}{\n<li><b>$2</b>: $3</li>}gs'
    ;;
    *)  cat ;;
  esac
}

staredit_normalize_text_bytes() {
  local mode="${1:-text}"
  python3 -c '
import sys

mode = sys.argv[1]
raw = sys.stdin.buffer.read()
text = raw.decode("utf-8", "surrogateescape")
cp1252 = {
    0x80: "€", 0x82: "‚", 0x83: "ƒ", 0x84: "„", 0x85: "…", 0x86: "†",
    0x87: "‡", 0x88: "ˆ", 0x89: "‰", 0x8A: "Š", 0x8B: "‹", 0x8C: "Œ",
    0x8E: "Ž", 0x91: "‘", 0x92: "’", 0x93: "“", 0x94: "”", 0x95: "•",
    0x96: "–", 0x97: "—", 0x98: "˜", 0x99: "™", 0x9A: "š", 0x9B: "›",
    0x9C: "œ", 0x9E: "ž", 0x9F: "Ÿ", 0xA0: " ", 0xAD: "",
}

out = []
for ch in text:
    code = ord(ch)
    if 0xDC80 <= code <= 0xDCFF:
        b = code - 0xDC00
        if b == 0xB7:
            out.append("&#183;" if mode == "markdown" else "·")
        elif b in cp1252:
            out.append(cp1252[b])
        elif b in (0x09, 0x0A, 0x0D):
            out.append(chr(b))
        elif b < 0x20 or 0x80 <= b <= 0x9F:
            continue
        else:
            out.append(chr(b))
        continue

    if code < 0x20 and ch not in "\t\n\r":
        continue
    if ch == "·" and mode == "markdown":
        out.append("&#183;")
    else:
        out.append(ch)

sys.stdout.write("".join(out))
' "$mode"
}

staredit_normalize_markdown_bytes() {
  staredit_normalize_text_bytes markdown
}

staredit_strip_centering_divs() {
  LC_ALL=C perl -0pe '
    s{<div style=(["])margin-left:auto;margin-right:auto;\s*text-align:center;\1>(.*?)</div>}{<br />$2<br />}gsi;
    s{<div style=([\x27])margin-left:auto;margin-right:auto;\s*text-align:center;\1>(.*?)</div>}{<br />$2<br />}gsi;
  '
}

staredit_expand_encase_boxes() {
  local mode="${1:-render}"
  LC_ALL=C awk -v mode="$mode" '
    {
      text = text $0 "\n"
    }

    END {
      encase_idx = 0
      pos = 1
      while ((rel = index(substr(text, pos), "<div class=\"encase\">")) > 0) {
        start = pos + rel - 1
        end = find_matching_div(text, start)
        if (!end) {
          if (mode == "report") {
            exit
          }
          printf "%s", substr(text, pos)
          exit
        }
        encase_idx++
        if (mode == "report") {
          report_encase(substr(text, start, end - start + 1), encase_idx)
        } else {
          printf "%s", substr(text, pos, start - pos)
          printf "%s", render_encase_box(substr(text, start, end - start + 1))
        }
        pos = end + 1
      }
      if (mode != "report")
        printf "%s", substr(text, pos)
    }

    function find_matching_div(s, start,    depth, pos, rel_open, rel_close, rel_gt) {
      depth = 0
      pos = start
      while (pos <= length(s)) {
        rel_open = index(substr(s, pos), "<div")
        rel_close = index(substr(s, pos), "</div>")

        if (!rel_open && !rel_close) return 0

        if (rel_open && (!rel_close || rel_open < rel_close)) {
          depth++
          pos += rel_open - 1
          rel_gt = index(substr(s, pos), ">")
          if (!rel_gt) return 0
          pos += rel_gt
        } else {
          depth--
          pos += rel_close + length("</div>") - 1
          if (depth == 0) return pos - 1
        }
      }
      return 0
    }

    function inner_div_html(block,    html) {
      html = block
      sub(/^<div[^>]*>/, "", html)
      sub(/<\/div>[[:space:]]*$/, "", html)
      return html
    }

    function trim_box_html(html) {
      while (sub(/^[[:space:]]*<br[[:space:]]*\/?>/, "", html)) {}
      while (sub(/<br[[:space:]]*\/?>[[:space:]]*$/, "", html)) {}
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", html)
      return html
    }

    function link_count(html,    tmp) {
      tmp = html
      return gsub(/<a [^>]*>/, "", tmp)
    }

    function non_smiley_image_count(html,    tmp) {
      tmp = html
      gsub(/<img[^>]*\/skins\/global_images\/smilies\/[^>]*>/, "", tmp)
      return gsub(/<img[^>]*>/, "", tmp)
    }

    function br_count(html,    tmp) {
      tmp = html
      return gsub(/<br[[:space:]]*\/?>/, "", tmp)
    }

    function preview_html(html,    preview) {
      preview = html
      gsub(/<br[[:space:]]*\/?>/, " ⏎ ", preview)
      gsub(/<[^>]+>/, "", preview)
      gsub(/&nbsp;/, " ", preview)
      gsub(/[[:space:]]+/, " ", preview)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", preview)
      if (length(preview) > 120) preview = substr(preview, 1, 117) "..."
      return preview
    }

    function encase_strategy(html) {
      if (is_code_encase(html)) return "procedural"
      if (is_callout_encase(html)) return "reference"
      return "plain"
    }

    function is_code_encase(html,    hits) {
      if (html ~ /<pre[[:space:]>]/) return 1

      hits = 0
      if (html ~ /(^|<br[[:space:]]*\/?>)[[:space:]]*(Players|Conditions|Actions):/) hits++
      if (html ~ /Preserve Trigger|Current Player|All Players|Countdown Timer|countdown timer/) hits++
      if (html ~ /(^|<br[[:space:]]*\/?>)[[:space:]]*(Give|Center|Order|Set|Add|Subtract|Create|Move|Kill|Remove|Generate|Place) /) hits++
      if (br_count(html) >= 3 && html ~ /(Give |Center |Order |Set |Add |Subtract |Create |Move |Kill |Remove )/) hits++

      return hits >= 2
    }

    function is_callout_encase(html,    links, images) {
      links = link_count(html)
      images = non_smiley_image_count(html)

      if (images > 0) return 1
      if (links >= 4) return 1
      if (html ~ /<b><u>[^<]+<\/u><\/b>/ && (links > 0 || br_count(html) >= 4)) return 1

      return 0
    }

    function report_encase(box, idx,    content) {
      content = trim_box_html(inner_div_html(box))
      if (content == "") return
      printf "%d\t%s\t%s\n", idx, encase_strategy(content), preview_html(content)
    }

    function render_encase_box(box,    content, strategy) {
      content = trim_box_html(inner_div_html(box))
      if (content == "") return content
      strategy = encase_strategy(content)

      if (strategy == "procedural")
        return "<div class=\"code\">" content "</div>"

      if (strategy == "reference")
        return "<div class=\"quote_box\"><div class=\"quote_content\">" content "</div></div>"

      return content
    }
  '
}

staredit_expand_trigger_boxes() {
  LC_ALL=C awk '
    {
      text = text $0 "\n"
    }

    END {
      pos = 1
      while ((rel = index(substr(text, pos), "<div class=\"box trigger\">")) > 0) {
        start = pos + rel - 1
        printf "%s", substr(text, pos, start - pos)
        end = find_matching_div(text, start)
        if (!end) {
          printf "%s", substr(text, start)
          exit
        }
        printf "%s", render_trigger_box(substr(text, start, end - start + 1))
        pos = end + 1
      }
      printf "%s", substr(text, pos)
    }

    function find_matching_div(s, start,    depth, pos, rel_open, rel_close, rel_gt) {
      depth = 0
      pos = start
      while (pos <= length(s)) {
        rel_open = index(substr(s, pos), "<div")
        rel_close = index(substr(s, pos), "</div>")

        if (!rel_open && !rel_close) return 0

        if (rel_open && (!rel_close || rel_open < rel_close)) {
          depth++
          pos += rel_open - 1
          rel_gt = index(substr(s, pos), ">")
          if (!rel_gt) return 0
          pos += rel_gt
        } else {
          depth--
          pos += rel_close + length("</div>") - 1
          if (depth == 0) return pos - 1
        }
      }
      return 0
    }

    function render_trigger_box(box,    out, content, sec_title, section_body, item, next_start, rem) {
      gsub(/<span[^>]*style=["\047][^>]*color:[^>]*>/, "", box)
      gsub(/<font[^>]*color=["\047][^>]*>/, "", box)
      gsub(/<\/span>/, "", box)
      gsub(/<\/font>/, "", box)

      if (!match(box, /<div class="title center">([^<]*)<\/div>/, m)) return box
      out = "<div class=\"code\"><h1>" m[1] "</h1>"

      if (!match(box, /<div class="infoBox"><div class="info leftenend">/)) return box
      content = substr(box, RSTART + RLENGTH)
      sub(/<\/div><\/div><\/div><\/div>[[:space:]]*$/, "", content)

      while (match(content, /<div class="subTitleBox"><div class="subTitle">([^<]*)<\/div><\/div><div>/, m)) {
        sec_title = m[1]
        content = substr(content, RSTART + RLENGTH)
        next_start = index(content, "<div class=\"subTitleBox\"><div class=\"subTitle\">")

        if (next_start) {
          section_body = substr(content, 1, next_start - 1)
          content = substr(content, next_start)
        } else {
          section_body = content
          content = ""
        }

        out = out "<h2>" sec_title "</h2><ul>"
        rem = section_body
        while (match(rem, /<li class=["\047]listitem["\047]>/)) {
          rem = substr(rem, RSTART + RLENGTH)
          if (match(rem, /<li class=["\047]listitem["\047]>|<\/div>[[:space:]]*$/, n)) {
            item = substr(rem, 1, RSTART - 1)
            rem = substr(rem, RSTART)
          } else {
            item = rem
            rem = ""
          }
          gsub(/<br[[:space:]]*\/?>/, "", item)
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", item)
          if (item != "") out = out "<li>" item "</li>"
        }
        out = out "</ul>"
      }

      return out "</div>"
    }
  '
}

staredit_expand_collapse_boxes() {
  LC_ALL=C awk '
    {
      text = text $0 "\n"
    }

    END {
      pos = 1
      while ((rel = index(substr(text, pos), "<div class=\"collapse\"")) > 0) {
        start = pos + rel - 1
        printf "%s", substr(text, pos, start - pos)

        collapse_end = find_matching_div(text, start)
        if (!collapse_end) {
          printf "%s", substr(text, start)
          exit
        }

        after_collapse = collapse_end + 1
        rel_content = index(substr(text, after_collapse), "<div class=\"collapse_content\"")
        if (!rel_content) {
          printf "%s", substr(text, start, collapse_end - start + 1)
          pos = after_collapse
          continue
        }

        content_start = after_collapse + rel_content - 1
        between = substr(text, after_collapse, content_start - after_collapse)
        if (between !~ /^[[:space:]]*$/) {
          printf "%s", substr(text, start, collapse_end - start + 1)
          pos = after_collapse
          continue
        }

        content_end = find_matching_div(text, content_start)
        if (!content_end) {
          printf "%s", substr(text, start)
          exit
        }

        printf "%s", render_collapse_box(substr(text, start, collapse_end - start + 1), substr(text, content_start, content_end - content_start + 1))
        pos = content_end + 1
      }

      printf "%s", substr(text, pos)
    }

    function find_matching_div(s, start,    depth, pos, rel_open, rel_close, rel_gt) {
      depth = 0
      pos = start
      while (pos <= length(s)) {
        rel_open = index(substr(s, pos), "<div")
        rel_close = index(substr(s, pos), "</div>")

        if (!rel_open && !rel_close) return 0

        if (rel_open && (!rel_close || rel_open < rel_close)) {
          depth++
          pos += rel_open - 1
          rel_gt = index(substr(s, pos), ">")
          if (!rel_gt) return 0
          pos += rel_gt
        } else {
          depth--
          pos += rel_close + length("</div>") - 1
          if (depth == 0) return pos - 1
        }
      }
      return 0
    }

    function inner_div_html(block,    html) {
      html = block
      sub(/^<div[^>]*>/, "", html)
      sub(/<\/div>[[:space:]]*$/, "", html)
      return html
    }

    function render_collapse_box(title_block, content_block,    title, content, out) {
      title = inner_div_html(title_block)
      gsub(/<[^>]+>/, "", title)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", title)

      content = inner_div_html(content_block)
      sub(/^[[:space:]]*<br[[:space:]]*\/?>/, "", content)
      gsub(/[[:space:]]+$/, "", content)

      if (content ~ /<div class="code">/ || content ~ /<div class="quote_box">/) {
        out = ""
        if (title != "") out = out "<p><strong>" title "</strong></p>"
        if (content != "") out = out content
        return out
      }

      out = "<div class=\"code\">"
      if (title != "") out = out title
      if (title != "" && content != "") out = out "<br />"
      if (content != "") out = out content
      return out "</div>"
    }
  '
}

staredit_normalize_quote_names() {
  LC_ALL=C awk '
    {
      text = text $0 "\n"
    }

    END {
      pos = 1
      open_tag = "<div class=\"quote_name\">"
      close_tag = "</div>"

      while ((rel = index(substr(text, pos), open_tag)) > 0) {
        start = pos + rel - 1
        printf "%s", substr(text, pos, start - pos)

        content_start = start + length(open_tag)
        rel_end = index(substr(text, content_start), close_tag)
        if (!rel_end) {
          printf "%s", substr(text, start)
          exit
        }

        content = substr(text, content_start, rel_end - 1)
        gsub(/<[^>]+>/, "", content)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", content)

        printf "%s%s%s", open_tag, content, close_tag
        pos = content_start + rel_end + length(close_tag) - 1
      }

      printf "%s", substr(text, pos)
    }
  '
}

staredit_post_markdown_fixes() {
  LC_ALL=C awk '
    function emit_code(    lines, n, i) {
      while (sub(/^\n/, "", code_buf)) {}
      while (sub(/\n$/, "", code_buf)) {}
      print code_prefix "```"
      if (code_buf != "") {
        n = split(code_buf, lines, /\n/)
        for (i = 1; i <= n; i++) print code_prefix lines[i]
      }
      print code_prefix "```"
      in_code = 0
      code_buf = ""
      code_prefix = ""
      code_prefix_bare = ""
    }

    match($0, /^((> )*)<div class="codeboxheader">$/, m) {
      in_header = 1
      header_prefix = m[1]
      next
    }

    in_header {
      if ($0 == header_prefix "</div>") {
        in_header = 0
        header_prefix = ""
      }
      next
    }

    match($0, /^((> )*)<div class="code">$/, m) {
      in_code = 1
      code_prefix = m[1]
      code_prefix_bare = code_prefix
      sub(/ $/, "", code_prefix_bare)
      code_buf = ""
      next
    }

    in_code {
      if ($0 == code_prefix "</div>") {
        emit_code()
        next
      }
      line = $0
      if (code_prefix_bare != "" && line == code_prefix_bare)
        line = ""
      else if (code_prefix != "" && index(line, code_prefix) == 1)
        line = substr(line, length(code_prefix) + 1)
      code_buf = code_buf line "\n"
      next
    }

    { print }
  '
}

thread_to_json() {
  html="$1"
  thread_id="$2"
  html="$(printf '%s' "$html" | staredit_normalize_text_bytes)"
  title="$(get_thread_title "$html" "$thread_id")"
  poll_json="$(parse_poll "$html")"

  posts_json="$(echo "$html" | LC_ALL=C awk '
    # ── State flags ──────────────────────────────────────────────
    # in_header   : inside <div class="post_header">
    # in_content  : inside <div class="post_content"> up to post_bottom_border

    /class="post_header"/ {
      # flush the previous post (if any) before starting a new one
      if (post_id != "") {
        flush_post()    # TODO: emit one JSON object (see below)
      }
      in_header = 1
      timestamp_orig = ""; timestamp = ""; author = ""; author_id = ""; rank = ""; avatar_url = ""; signature = ""; post_url = ""; post_num = ""; content = ""; in_post_left = 0
    }

    # ── Header field extraction (each on its own line) ───────────
    in_header && /<span>[^<]/ {
      # First plain <span> in the header holds the timestamp
      if (timestamp_orig == "" && match($0, /<span>([^<]+)<\/span>/, m)) {
        timestamp_orig = m[1]
        timestamp = parse_timestamp(timestamp_orig)
      }
    }

    in_header && /class="member"/ {
      if (match($0, /class="member"[^>]*>([^<]+)<\/a>/, m))
        author = m[1]
      if (match($0, /href="\/profile\/([0-9]+)\/"/, m))
        author_id = m[1]
      if (match($0, /src="\/skins\/ranks\/[0-9]+\/([0-9]+)\.png"/, m))
        rank = m[1]
    }

    in_header && /class="right"/ {
      if (match($0, /Post <a href="([^"]+)">#([0-9]+)<\/a>/, m)) {
        post_url = m[1]
        post_num = m[2]
      }
    }

    # ── Post ID sits on the line just after the header closes ─────
    match($0, /id="post_id_([0-9]+)"/, m) {
      post_id  = m[1]
      in_header = 0
    }

    # ── post_left: avatar (first img inside the div) ─────────────
    /class="post_left"/ {
      in_post_left = 1
    }

    in_post_left && /uploads\/avatars/ {
      if (match($0, /src="([^"]+)"/, m))
        avatar_url = m[1]
      in_post_left = 0
    }

    # ── Content collection ────────────────────────────────────────
    /class="post_content"/ {
      in_content = 1
      in_post_left = 0
      next   # skip the opening tag line itself
    }

    in_content && /class="post_bottom_border"/ {
      in_content = 0
      gsub(/([[:space:]]|<br[[:space:]]*\/?>)+$/, "", content)
    }

    in_content {
      gsub(/^[[:space:]]+|[[:space:]]+$/, "")
      content = content $0 "\n"
    }

    /class=\x27signature_container\x27/ {
      if (match($0, /class=\x27signature_container\x27>(.+)<\/div>$/, m))
        signature = m[1]
    }

    END {
      if (post_id != "") flush_post()
    }

    function flush_post(    safe_content, em, rm, edit_count, edit_ts_orig, edit_ts, edit_author, edit_reason, tail) {
      edit_count = 0; edit_ts_orig = ""; edit_ts = ""; edit_author = ""; edit_reason = ""
      if (match(content, /<br><span class=\x27small gray italic\x27>Post has been edited ([0-9]+) time\(s\), last time on ([A-Za-z]+ [0-9]+ [0-9]+, [0-9]+:[0-9]+ [ap]m) by ([^<]+)<\/span>$/, em)) {
        edit_count   = em[1] + 0
        edit_ts_orig = em[2]
        tail         = em[3]
        if (match(tail, /^([^.]+)\. Reason: (.+)$/, rm)) {
          edit_author = rm[1]
          edit_reason = rm[2]
          gsub(/[[:space:]]+$/, "", edit_reason)
        } else {
          edit_author = tail
          sub(/\.[[:space:]]*$/, "", edit_author)
        }
        edit_ts = parse_timestamp(edit_ts_orig)
        sub(/<br><span class=\x27small gray italic\x27>Post has been edited [0-9]+ time\(s\), last time on [A-Za-z]+ [0-9]+ [0-9]+, [0-9]+:[0-9]+ [ap]m by [^<]+<\/span>$/, "", content)
        gsub(/([[:space:]]|<br[[:space:]]*\/?>)+$/, "", content)
      }
      gsub(/\267/, "\\&#183;", content)
      gsub(/[\001-\010\013\014\016-\037]/, "", content)
      safe_content = content
      gsub(/\n/, "\x02", safe_content)
      print post_id "\x01" post_num "\x01" post_url \
            "\x01" timestamp_orig "\x01" timestamp \
            "\x01" author "\x01" author_id "\x01" rank "\x01" avatar_url "\x01" signature \
            "\x01" safe_content \
            "\x01" edit_count "\x01" edit_ts_orig "\x01" edit_ts "\x01" edit_author "\x01" edit_reason
      post_id = ""
    }

    function parse_timestamp(ts,    i, months, month_num, parts, date_part, time_part, dp, tp, ap, mon, day, year, hour, min, ampm) {
      split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", months, " ")
      for (i = 1; i <= 12; i++) month_num[months[i]] = i

      split(ts, parts, ",")
      date_part = parts[1]
      time_part = parts[2]

      split(date_part, dp, " ")
      mon  = month_num[dp[1]]
      day  = dp[2] + 0
      year = dp[3] + 0

      gsub(/^[[:space:]]+/, "", time_part)
      split(time_part, tp, ":")
      hour = tp[1] + 0
      split(tp[2], ap, " ")
      min  = ap[1] + 0
      ampm = ap[2]

      if (ampm == "am" && hour == 12) hour = 0
      if (ampm == "pm" && hour != 12) hour += 12

      return sprintf("%04d-%02d-%02dT%02d:%02d:00", year, mon, day, hour, min)
    }
  ' | while IFS=$'\x01' read -r post_id post_num post_url timestamp_orig timestamp author author_id rank avatar_url signature content edit_count edit_ts_orig edit_ts edit_author edit_reason; do
        content="$(printf '%s' "$content" | tr '\002' '\n')"

        # Extract attachments, then strip the attachment section from content
        attachments_json="$(printf '%s' "$content" | LC_ALL=C awk '
          /class="attachmentbox"/ {
            if (filename != "") print filename "\x01" hits "\x01" size
            filename = ""; hits = ""; size = ""; in_attach = 1; next
          }
          in_attach && match($0, /href=[^>]+>([^<]+)<\/a>/, m) { filename = m[1] }
          in_attach && match($0, /Hits: ([0-9]+) Size: ([^<]+)/, m) {
            hits = m[1]; size = m[2]; gsub(/[[:space:]]+$/, "", size)
          }
          END { if (filename != "") print filename "\x01" hits "\x01" size }
        ' | while IFS=$'\x01' read -r fname fhits fsize; do
            jq -n --arg fn "$fname" --arg h "$fhits" --arg s "$fsize" --arg pid "$post_id" \
              '{"filename_orig": $fn, "filename_disk": ($pid + "-" + $fn), "hits": ($h | tonumber), "size": $s}'
          done | jq -s '.')"

        content="$(printf '%s' "$content" | LC_ALL=C awk '/<b>Attachments:<\/b>/ { exit } { print }')"
        content="${content%$'\n'}"

        markdown="$(printf '%s' "$content" \
          | staredit_normalize_markdown_bytes \
          | staredit_pre_markdown_fixes "$post_id" \
          | staredit_strip_centering_divs \
          | staredit_expand_encase_boxes \
          | staredit_expand_trigger_boxes \
          | staredit_expand_collapse_boxes \
          | staredit_normalize_quote_names \
          | sed "s|<span style='[^']*'>||g" \
          | sed "s|</span>||g" \
          | sed 's/ class="image_clickable"//g' \
          | sed 's/ id="image_clickable_[^"]*"//g' \
          | sed 's|<div class="quote_name">Quote from <img[^>]*><a [^>]*>\([^<]*\)</a></div>|<div class="quote_name">Quote from \1</div>|g' \
          | sed 's|<div class="quote_name">Quote from <a [^>]*>\([^<]*\)</a></div>|<div class="quote_name">Quote from \1</div>|g' \
          | sed 's|<div class="quote_titleBox"><div class="quote_title"><div class="quote_nameBox"><div class="quote_name">Quote from \([^<]*\)</div></div></div></div>|<p><em>Quote from \1</em></p>|g' \
          | sed 's|<div class="quote_titleBox"><div class="quote_title"><div class="quote_nameBox"><div class="quote_name">Quote</div></div></div></div>|<p><em>Quote</em></p>|g' \
          | sed 's|<iframe class=\"youtube-player\" type=\"text/html\" width=\"640\" height=\"385\" src=\"\([^"]*\)\" frameborder=\"0\"></iframe>|<a href="\1">YouTube</a>|g' \
          | sed 's|\([^>]\)<u>\([^<]*\)</u>\([^<]\)|\1<b>\2</b>\3|g' \
          | sed 's|<b><i><u>\([^<]*\)</u></i></b>|<i><b>\1</b></i>|g' \
          | sed 's|<u><i><b>\([^<]*\)</b></i></u>|<i><b>\1</b></i>|g' \
          | sed 's|<i><b><u>\([^<]*\)</i></b></u>|<i><b>\1</b></i>|g' \
          | sed 's|<br /><u>\([^<]*\)</u><br />|<br /><h2>\1</h2>|g' \
          | sed 's|<br /><b><u>\([^<]*\)</u></b><br />|<br /><h2>\1</h2>|g' \
          | sed 's|<br /><u><b>\([^<]*\)</b></u><br />|<br /><h2>\1</h2>|g' \
          | sed 's|<br /><b><u>\([^<]*\)</b></u><br />|<br /><h2>\1</h2>|g' \
          | sed 's|<br /><u><b>\([^<]*\)</u></b><br />|<br /><h2>\1</h2>|g' \
          | sed 's|<div class="quote_box">|<blockquote>|g' \
          | sed 's|<div class="quote_content">||g' \
          | sed 's|</div></div>|</blockquote>|g' \
          | pandoc --from=html --to=gfm --wrap=none \
          | staredit_post_markdown_fixes \
          | sed 's|<\(https\?://[^>]*\)>|[\1](\1)|g')"

        # jq handles all JSON string escaping safely
        jq -n \
          --arg pid            "$post_id"         \
          --arg pnum           "$post_num"        \
          --arg purl           "$post_url"        \
          --arg timestamp_orig "$timestamp_orig"  \
          --arg timestamp      "$timestamp"       \
          --arg author         "$author"          \
          --arg author_id      "$author_id"       \
          --arg rank           "$rank"            \
          --arg avatar_url     "$avatar_url"      \
          --arg signature      "$signature"       \
          --arg content        "$content"         \
          --arg markdown       "$markdown"        \
          --arg edit_count     "$edit_count"      \
          --arg edit_ts_orig   "$edit_ts_orig"    \
          --arg edit_ts        "$edit_ts"         \
          --arg edit_author    "$edit_author"     \
          --arg edit_reason    "$edit_reason"     \
          --argjson attachments "$attachments_json" \
          '{post: {id:$pid, num:$pnum, url:$purl},
            timestamp: {orig:$timestamp_orig, iso8601:$timestamp},
            author: {name:$author, profile_id:$author_id, rank:$rank, avatar_url:$avatar_url, signature:$signature},
            content: {orig:$content, markdown:$markdown,
              edited: (if $edit_author != "" then {count: ($edit_count | tonumber), timestamp: {orig: $edit_ts_orig, iso8601: $edit_ts}, editor: $edit_author, reason: (if $edit_reason != "" then $edit_reason else null end)} else null end),
              attachments: $attachments}}'
      done \
    | jq -s '.')"   # collect the stream of objects into an array

  jq -n \
    --arg  tid   "$thread_id" \
    --arg  title "$title"     \
    --argjson poll  "$poll_json"  \
    --argjson posts "$posts_json" \
    '{thread_id:$tid, title:$title, poll:$poll, posts:$posts}'
}
