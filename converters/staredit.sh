# Avatar URL normalizer. Malformed avatar URLs can here be fixed.
staredit_normalize_avatar_url() {
  local url="$1" user_id="$2" post_id="$3"
  printf '%s' "$url"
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
          -e "s|</div></div><br /><div class=\"encase\"><br /><span style='color:#DFA51C'><u><b>The Changes</b></u><br /><span style='font-size:6px'>[^<]*</span></span><br />|</div></div><h2>The Changes</h2>|" \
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
    303099)
      sed -e "s|<div class=\"encase\"><span style='color:#CE091D'><span style='font-size:22px'><span style='font-family:Impact'><div style='margin-left:auto;margin-right:auto; text-align:center;'>O L I G A R C H Y</div></span></span></span></div><br /><br />|<h1>O L I G A R C H Y</h1>|" \
          -e "s|<div class=\"encase\"><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='font-size:14px'><span style='font-family:Times'>Size : 128 x 192<br />Players: 6<br />Terrain : Jungle<br />EUD: No</span></div></span></div><br /><br /><div class=\"encase\"><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='font-family:Times'>|Size : 128 x 192<br />Players: 6<br />Terrain : Jungle<br />EUD: No<br /><br />|" \
          -e "s|</span></div></div><br /><br /><div class=\"encase\"><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='color:#CE091D'><span style='font-family:Impact'><span style='font-size:18px'>GAMEPLAY</span></span></span></div><br /></div><br /><br /><div class=\"encase\"><br /><div style='margin-left:auto;margin-right:auto; text-align:center;'><b><span style='color:#86EE59'><span style='font-family:Geneva'><span style='font-size:14px'>INVESTMENT</span></span></span></b></div><br /><span style='font-family:Times'>|<h2>GAMEPLAY</h2>\n<h3>INVESTMENT</h3>\n|" \
          -e "s|</span><br /><br /><br /><div style='margin-left:auto;margin-right:auto; text-align:center;'><img src=\"http://img192.imageshack.us/img192/9985/scscrnshot080411181603t.png\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(560722899)\" id=\"image_clickable_560722899\" class=\"image_clickable\"><img src=\"http://img7.imageshack.us/img7/9594/scscrnshot080411181618t.png\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(892696959)\" id=\"image_clickable_892696959\" class=\"image_clickable\"></div><div style='margin-left:auto;margin-right:auto; text-align:center;'><img src=\"http://img405.imageshack.us/img405/1127/scscrnshot080411182319t.png\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(681922090)\" id=\"image_clickable_681922090\" class=\"image_clickable\"></div><br /></div><br /><div class=\"encase\"><br /><div style='margin-left:auto;margin-right:auto; text-align:center;'><b><span style='color:#86EE59'><span style='font-family:Geneva'><span style='font-size:14px'>DRILLING FOR OIL</span></span></span></b></div><br /><span style='font-family:Times'>|<br /><br /><img src=\"http://img192.imageshack.us/img192/9985/scscrnshot080411181603t.png\" /><br /><br /><img src=\"http://img7.imageshack.us/img7/9594/scscrnshot080411181618t.png\" /><br /><br /><img src=\"http://img405.imageshack.us/img405/1127/scscrnshot080411182319t.png\" /><br /><br /><h3>DRILLING FOR OIL</h3>\n|" \
          -e "s|</span><br /><div style='margin-left:auto;margin-right:auto; text-align:center;'><br /><br /><img src=\"http://img16.imageshack.us/img16/2145/scscrnshot080411182013t.png\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(512507442)\" id=\"image_clickable_512507442\" class=\"image_clickable\"><img src=\"http://img3.imageshack.us/img3/9469/scscrnshot080411182657t.png\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(243680014)\" id=\"image_clickable_243680014\" class=\"image_clickable\"><img src=\"http://img96.imageshack.us/img96/3112/scscrnshot080411181811t.png\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(541736962)\" id=\"image_clickable_541736962\" class=\"image_clickable\"></div><br /></div><br /><div class=\"encase\"><br /><div style='margin-left:auto;margin-right:auto; text-align:center;'><b><span style='color:#86EE59'><span style='font-family:Geneva'><span style='font-size:14px'>EVENTS</span></span></span></b></div><br /><span style='font-family:Times'>|<br /><br /><img src=\"http://img16.imageshack.us/img16/2145/scscrnshot080411182013t.png\" /><br /><br /><img src=\"http://img3.imageshack.us/img3/9469/scscrnshot080411182657t.png\" /><br /><br /><img src=\"http://img96.imageshack.us/img96/3112/scscrnshot080411181811t.png\" /><br /><br /><h3>EVENTS</h3>\n|" \
          -e "s|</span><br /><br /><br /><div style='margin-left:auto;margin-right:auto; text-align:center;'><img src=\"http://img84.imageshack.us/img84/3888/scscrnshot080411181624t.png\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(631750828)\" id=\"image_clickable_631750828\" class=\"image_clickable\"><img src=\"http://img94.imageshack.us/img94/7397/scscrnshot080411182332t.png\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(829541390)\" id=\"image_clickable_829541390\" class=\"image_clickable\"><img src=\"http://img27.imageshack.us/img27/473/scscrnshot080411182618t.png\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(122785152)\" id=\"image_clickable_122785152\" class=\"image_clickable\"></div><br /></div><br /><br /><div class=\"encase\"><br /><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='color:#CE091D'><span style='font-family:Impact'><span style='font-size:18px'>FINAL NOTES</span></span></span></div><br /><span style='font-family:Times'>|<br /><br /><img src=\"http://img84.imageshack.us/img84/3888/scscrnshot080411181624t.png\" /><br /><br /><img src=\"http://img94.imageshack.us/img94/7397/scscrnshot080411182332t.png\" /><br /><br /><img src=\"http://img27.imageshack.us/img27/473/scscrnshot080411182618t.png\" /><br /><br /><h3>FINAL NOTES</h3>\n|" \
          -e "s|</span><br /></div><br /><br /><div class=\"encase\"><br /><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='font-family:Impact'><span style='font-size:18px'><span style='color:#CE091D'>DOWNLOAD</span></span></span></div><br /><span style='font-size:14px'><span style='font-family:Times'>Can now be hosted openly on BNET, spread this map as u like, hopefully it becomes popular.<br /><br />EDIT: New version is now attached</span></span><br /><br /></div>|<h3>DOWNLOAD</h3>Can now be hosted openly on BNET, spread this map as u like, hopefully it becomes popular.<br /><br />EDIT: New version is now attached|"
    ;;
    314753)
      sed -e "s|’|'|g" \
          -e "s|<span style='color:#00cc66'><u>\([^<]*\)</u></span>|<b>\1</b>|g" \
          -e "s|<span style='color:#00cc66'>\([^:]*\):</span>|<b>\1:</b>|g" \
          -e "s|<span style='color:#0099ff'>\([^:]*\):</span><span style='color:#00cc66'>|<b>\1:</b>|g" \
          -e "s|<span style='color:#0099ff'>\([^<]*\)</span>|<b>\1</b>|g" \
          -e "s|<div class=\"encase\"><br /><span style='font-size:22px'>\([^<]*\)</span><br /></div><br />|<h2>\1</h2>\n|g" \
          -e "s|<div class=\"encase\"><br />||g" \
          -e "s|</div>$||" \
          -e "s|\[collapse \([^]]*\)\]<br /><img src=\"\([^\"]*\)\"[^>]*><br /><br /><span style='font-size:12px'><u>Active spells:</u>|<h3>\1</h3>\n<img src=\"\2\" />\n<h4>Active spells</h4>\n<ol>|g" \
          -e "s|</span></span>\[/collapse\]<br />|</span>\n</ol>\n|g" \
          -e "s|</span>\[/collapse\]<br />|</ol>\n|g" \
          -e "s|</span></span>\[/collapse\]$|</span>\n</ol>|" \
          -e "s|</span>\[/collapse\]$|</ol>|" \
          -e "s|<u>Passive spells:</u>|</ol>\n\n<h4>Passive spells</h4>\n<ol>|g" \
      | perl -0pe 's{<ol>(.*?)</ol>}{my $block=$1; $block =~ s{<span style='\''color:#0099ff'\''>\s*\([0-9]+\)\s*([^<]*?)\s*:\s*</span><span style='\''color:#00cc66'\''>\s*}{\n__SPELL__$1__SEP__}g; $block =~ s{<b>\s*\([0-9]+\)\s*([^<:]*?)\s*:\s*</b>\s*(?:<span style='\''color:#00cc66'\''>)?\s*}{\n__SPELL__$1__SEP__}g; my @parts = split(/\n__SPELL__/, $block); shift @parts; if (@parts) { my @items; for my $part (@parts) { my ($name,$rest)=split(/__SEP__/, $part, 2); $name //= q{}; $rest //= q{}; my @bullets = $rest =~ /(?:<br \/>|^)»\s*(.*?)(?=<br \/>|$)/g; $rest =~ s{(?:<br />|^)»\s*.*?(?=<br />|$)}{}g; $rest =~ s{</span>}{}g; $rest =~ s{(?:<br />)+$}{}g; $name =~ s/^\s+|\s+$//g; $rest =~ s/^\s+|\s+$//g; my $extra = @bullets ? "<ul>" . join("", map { "<li>$_</li>" } @bullets) . "</ul>" : q{}; push @items, "<li><b>$name</b>: $rest$extra</li>"; } "<ol>\n" . join("\n", @items) . "\n</ol>" } else { $block =~ s{(?:<br />)?((?:»\s*.*?(?=<br />|$))(?:<br />»\s*.*?(?=<br />|$))*)}{my @items=$1 =~ /»\s*(.*?)(?=<br \/>|$)/g; @items ? "<ul>" . join("", map { "<li>$_</li>" } @items) . "</ul>" : $1}gse; "<ol>$block</ol>" }}gse; s{(?:<br />)?((?:»\s*.*?(?=<br />|$))(?:<br />»\s*.*?(?=<br />|$))*)}{my @items=$1 =~ /»\s*(.*?)(?=<br \/>|$)/g; @items ? "<ul>" . join("", map { "<li>$_</li>" } @items) . "</ul>" : $1}gse'
    ;;
    328841)
      sed -e "s|<br />\([^<]*\)<br /><div class=\"collapse\"|<h3>\1</h3><div class=\"collapse\"|g" \
          -e "s|<u><b>Meltdown (2):</b></u>|<h4>Meltdown (2):</h4>|" \
          -e "s|<u><b>Kill All Buildings (3):</b></u>|<h4>Kill All Buildings (3):</h4>|" \
          -e "s|<b><u>Burn 25&#37; Mice Money (1)</u></b>|<h4>Burn 25% Mice Money (1)</h4>|g" \
          -e "s|<b><u>Burn Base Minerals (2)</u></b>|<h4>Burn Base Minerals (2)</h4>|g" \
          -e "s|<b><u>\([^<]*\)</u></b>|<h2>\1</h2>|g" \
          -e "s|<div class=\"encase\">||g" \
          -e "s|</div></div><br /><br />|</div><br /><br />|g" \
          -e "s|<b><u><span style='color:#CE091D'>TIP:</span></u></b>|<b>TIP:</b>|g"
    ;;
    330429)
      sed -e "s|<div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='font-size:15px'><span style='color:#[a-fA-F0-9]*'><b>\([^<]*\)</b></span> :: <span style='color:#333399'>\([^<]*\)</span></span>|<h3>\1 - \2</h3>|g" \
          -e "s|<u><b>\([0-9.]*\)</b></u>|<h3>\1</h3>|g"
    ;;
    342578)
      sed -e "s|</div><br /><br /><div class=\"encase\"><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='color:#99FF33'><span style='font-size:18px'>HOW SPELLS WORK</span></span><br /><br /><span style='color:#EBEE80'>|<h1>HOW SPELLS WORK</h1>|" \
          -e "s|–|-|g"
    ;;
    337640)
      sed -e "s|<span style='color:#000000'>?</span>||g"
    ;;
    344353)
      sed -e "s|<div class=\"encase\"><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='font-size:22px'><span style='color:#B5E61D'><span style='font-family:Courier'><b><u>Galaxia</u></b></span></span></span></div><br /><br /><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='font-size:16px'><i>\([^<]*\)</i></span></div><br /><br /><div style='margin-left:auto;margin-right:auto; text-align:center;'><b>Latest version:</b>|<h1>Galaxia</h1><i>\1</i><br /><br /><b>Latest version:</b>|" \
          -e "s|<hr class='bbcodeline' style='width:100%'><span style='color:#EBEE80'><b><span style='font-size:18px'>\([^<]*\)</span></b></span><br /><div class=\"encase\">\(<br />\)\{0,1\}|<h2>\1</h2>|g"
    ;;
    348539)
      sed -e "s|<br /><span style='color:#000000'>WWWWWWWWWW</span>|<br />|g" \
          -e "s|<div class=\"encase\"><br /><span style='font-size:22px'><b><span style='color:#FF0000'>MA</span><span style='color:#FF2200'>RA</span><span style='color:#FF4400'>UD</span><span style='color:#FF6600'>ER&#039;</span><span style='color:#FF8800'>S R</span><span style='color:#FFAA00'>EV</span><span style='color:#FFCC00'>EL</span></b></span><br /></div>|<h1>MARAUDER'S REVEL</h1>|" \
          -e "s|<div class=\"encase\"><br /><span style='font-size:15px'><b><span style='color:#FFCC00'>\([^<]*\)</span></b></span><br />|<h2>\1</h2>|g" \
          -e "s|<span style='color:#FF8800'>\([^<]*\)</span><span style='color:#FFCC66'>|<b>\1</b>|g" \
          -e "s|<h2>Special Features</h2><br />|<h2>Special Features</h2>\n<ul>|" \
          -e "s|¤ <span style='color:#FFCC66'>\([^<]*\)</span><br />|<li>\1</li>|g" \
          -e "s|</div><br /><h2>Magician</h2>|</ul>\n<h2>Magician</h2>|" \
          -e "s|<br />Active Spells:<br />|<br /><h3>Active Spells</h3>|g; s|<br />Passive Spells:<br />|<br /><h3>Passive Spells</h3>|g"
    ;;
    350170)
      sed -e "s|<div class=\"encase\"><span style='color:#33BBFF'>\([^<]*\)</span></div>\(<br />\)\{0,1\}|<h2>\1</h2>|g" \
          -e "s|<img src|<br /><img src|g" \
          -e "s|<br /><br /><img src|<br /><img src|g"
    ;;
    352737)
      sed -e "s|<div class=\"encase\"><span style='color:#FF0000'><b>\([^<]*\)</b></span></div>|<h2>\1</h2>|g" \
          -e "s|»|~|g"
    ;;
    354620)
      sed -e "s|\[/line\]||g" \
          -e "s|.png\\\|.png|g" \
          -e "s|<br />Randomly placed capturable civilians/ammo using a burrowed zerg system<br />Kool-Aid Man randomly busts through portions of your house<br />Waves upon waves of different flavor Kool-aids<br /><span style='color:#CE091D'>Random side missions</span><br /><span style='color:#CE091D'>Mini-bosses</span><br /><span style='color:#CE091D'>Kool-Aid man as the ultimate final boss!</span>|<ul><li>Randomly placed capturable civilians/ammo using a burrowed zerg system</li><li>Kool-Aid Man randomly busts through portions of your house</li><li>Waves upon waves of different flavor Kool-aids</li><li>Random side missions *</li><li>Mini-bosses *</li><li>Kool-Aid man as the ultimate final boss! *</li></ul>|" \
          -e "s|<div class=\"quote_box\"><div class=\"quote_titleBox\"><div class=\"quote_title\"><div class=\"quote_nameBox\"><div class=\"quote_name\">Quote</div></div></div></div><div class=\"quote_content\"><div class=\"encase\"><br /><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='font-size:17px'><span style='color:#EBEE80'>\([^<]*\)</span></span></div><br /></div><br /><div style='margin-left:auto;margin-right:auto; text-align:center;'>|<h2>\1</h2>|g" \
          -e "s|<div class=\"quote_box\"><div class=\"quote_titleBox\"><div class=\"quote_title\"><div class=\"quote_nameBox\"><div class=\"quote_name\">Quote</div></div></div></div><div class=\"quote_content\"><div class=\"encase\"><br /><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='font-size:17px'><span style='color:#EBEE80'>Media:</span></span></div><br /></div><br /><div class=\"collapse\" style=\"cursor:pointer;\" onclick=\"javascript:showhidext('col_box_324577582')\">Collapsable Box<span class=\"right rightenend\"><img class=\"col_icon_small\" id=\"col_icon_col_box_324577582\" src='http://www.staredit.net/skins/1/images/expand.png'></span></div><div class=\"collapse_content\" name=\"col_hidden\" style=\"display:none;\" id=\"col_box_324577582\">|<h2>Media:</h2>|"
    ;;
    356882)
      sed -e "s|<div class=\"encase\"><span style='font-size:18px'><b><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='color:#3333CC'>~ ~ ~ Hero Palace ~ ~ ~</span></div></b></span><br /><br /></div>|<h1>Hero Palace</h1>|" \
          -e "s|<div class=\"encase\"><span style='color:#3333CC'><span style='font-size:14px'><b>\([^<]*\)</b></span></span><br /></div>|<h2>\1</h2>|g" \
          -e "s|<span style='font-size:14px'><span style='color:#009966'>~ \([^<]*\)</span></span>|<h4>\1</h4>|g" \
          -e "s|\([0-9]*\)\. <span style='color:#FFCC33'>\([^:]*\):</span>|\1. <b>\2:</b>|g"
    ;;
    360219)
      sed -e "s|<span style='font-family:Times'><div style='margin-left:auto;margin-right:auto; text-align:center;'><div class=\"encase\"><img src=\"http://i.imgur.com/Scy1JVE.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(610766283)\" id=\"image_clickable_610766283\" class=\"image_clickable\"><img src=\"http://i.imgur.com/aQpavOL.jpg\" style=\"max-width:500px; max-height:500px;\" onclick=\"javascript:show_image(431879810)\" id=\"image_clickable_431879810\" class=\"image_clickable\"></div><br /><span style='color:#00466e'><span style='font-size:22px'><b>- DIN HILL -</b></span></span>|<img src=\"http://i.imgur.com/Scy1JVE.jpg\" />\n<img src=\"http://i.imgur.com/aQpavOL.jpg\" />\n<h1>- DIN HILL -</h1>|" \
          -e "s|<span style='color:#00466e'><span style='font-size:20px'><b>\([^<]*\)</b></span></span>|<h2>\1</h2>|g" \
          -e "s| &nbsp; &nbsp;  &nbsp; &nbsp; \([a-zA-Z ]*\)&#58;<br />|<h4>\1:</h4>|g" \
          -e "s| &nbsp; &nbsp; \([A-Z]*\)&#58;<br />|<h3>\1</h3>|g" \
          -e "s| &nbsp;||g" \
          -e "s|<div class=\"codeboxheader\">Code</div><div class=\"codebox\">||"
    ;;
    363250)
      sed -e "s|<div class=\"encase\"><br /><span style='font-size:15px'><b>Master of Arms</b></span>|<br /><span style='font-size:15px'><b>Master of Arms</b></span>|" \
          -e "s|<span style='font-size:15px'><b>\([^<]*\)</b></span><br />|<h3>\1</h3>|g" \
          -e "s|<span style='color:#FF8800'>\([^:]*\): *</span><span style='color:#FFCC66'>|<b>\1:</b> |g"
    ;;
    363529)
      sed -e "s|<div class=\"encase\"><br />\([^<]*\)<br /><span style='color:#FFCC66'>|<h2>\1</h2><br />|g" \
          -e "s|<br /></div><br /><div class=\"encase\"><br /><img src|<br /><img src|" \
          -e "s|<img src|<br /><img src|g" \
          -e "s|previous maps.</span><br /><br /></div><br /><div class=\"encase\"><br />Tilset:|previous maps.<br /><br />Tilset:|"
    ;;
    364075)
      sed -e "s|<span style='font-size:15px'><b>\([^<]*\)</b></span><br />|<h2>\1</h2>|g" \
          -e "s|<span style='color:#1C57DF'>\([0-9]*\). \([^:]*\): *</span><span style='color:#20A1E7'>|\1. <b>\2</b>: |g"
    ;;
    364222)
      sed -e "s|<span style='font-size:15px'><b>\([^<]*\)</b></span><br />|<h2>\1</h2><br />|g" \
          -e "s|<span style='color:#FF8800'>\([0-9]*\): \([^:]*\): *</span><span style='color:#FFCC66'>|\1. <b>\2</b>: |g"
    ;;
    364486)
      sed -e "s|<div class=\"encase\"><div class=\"encase\"><div style='margin-left:auto;margin-right:auto; text-align:center;'><b><span style='font-size:22px'><span style='color:#86EE59'>R<span style='color:#EBEE80'>andom <span style='color:#86EE59'>B</span>unker <span style='color:#86EE59'>D</span>efense</span></span></span></b></div></div></div><div class=\"encase\"><div class=\"encase\"><b><span style='font-size:16px'><span style='color:#86EE59'>G<span style='color:#EBEE80'>ameplay <span style='color:#86EE59'>F</span>eatures</span></span></span></b></div>|<h1>Random Bunker Defense</h1><h2>Gameplay Features</h2>\n|" \
          -e "s|</div></div><div class=\"encase\"><div class=\"encase\"><b><span style='font-size:16px'><span style='color:#86EE59'>M<span style='color:#EBEE80'>edia</span></span></span></b></div><br />SOON<br /><br /></div><div class=\"encase\"><div class=\"encase\"><b><span style='font-size:16px'><span style='color:#86EE59'>C<span style='color:#EBEE80'>hangelog</span></span></span></b></div>|<h2>Media</h2>\nSOON\n\n<h2>Changelog</h2>|" \
          -e "s|<div class=\"encase\"><div class=\"encase\"><b><span style='font-size:16px'><span style='color:#86EE59'>D<span style='color:#EBEE80'>ownload</span></span></span></b></div>|<h2>Download</h2>|"
    ;;
    367769)
      sed -e "s|<div class=\"encase\"><span style='font-size:18px'>\([^<]*\)</span><br /><br />|<h2>\1</h2>|g" \
          -e "s|<span style='color:#[a-fA-F0-9]*'>\([0-9]*\).</span> <span style='color:#[a-fA-F0-9]*'>\([^:]*\): *</span><span style='color:#[a-fA-F0-9]*'>|\1. <b>\2</b>: |g"
    ;;
    367860)
      sed -e "s|<div class=\"encase\"><div style='margin-left:auto;margin-right:auto; text-align:center;'><img src=\"\([^\"]*\)\" style=\"max-width:300px; max-height:71px;\" onclick=\"javascript:show_image(247485183)\" id=\"image_clickable_247485183\" class=\"image_clickable\"><br /><img src=\"\([^\"]*\)\" style=\"max-width:300px; max-height:300px;\" onclick=\"javascript:show_image(863970361)\" id=\"image_clickable_863970361\" class=\"image_clickable\">|<img src=\"\1\" /><br /><img src=\"\2\" /><br />|" \
          -e "s|\([^<>]*\)<div class=\"progress_wrap\">|<br />\1 <div class=\"progress_wrap\">|g" \
          -e "s|<br />• |<br />- |g" \
          -e "s|<div class=\"encase\"><div style='margin-left:auto;margin-right:auto; text-align:center;'><span style='font-size:18px'><b><u>The Generals</u></b></div></span>|<h2>The Generals</h2>|" \
          -e "s|<span style='color:red'><b>\([^<]*\)</b></span>|<h3>\1</h3>|g" \
          -e "s|<div class=\"collapse\" style=\"cursor:pointer;\" onclick=\"javascript:showhidext('col_box_[0-9]*')\">Collapsable Box<span class=\"right rightenend\"><img class=\"col_icon_small\" id=\"col_icon_col_box_[0-9]*\" src='http://www.staredit.net/skins/1/images/expand.png'></span></div><div class=\"collapse_content\" name=\"col_hidden\" style=\"display:none;\" id=\"col_box_[0-9]*\">||g" \
          -e "s|<br /><u><b>\([0-9\/]*\)</u></b>|<h3>\1</h3>|g"
    ;;
    367896)
      sed -e "s|<div class=\"encase\"><span style='color:#418e64'><span style='font-size:14px'>\([^<]*\) ---</span></span>|<h2>\1</h2>|g" \
          -e "s|<div class=\"encase\"><img src|<img src|" \
          -e "s|<img src|<br /><img src|g" \
          -e "s|\t*\([0-9]*\): |\1. |g"
    ;;
    184967)
      sed -e "s|<u><br />If this post is too aggressive\([^<]*\)</u>|<br /><i>If this post is too aggressive\1</i>|"
    ;;
    245020)
      sed -e 's|<b><ul class="bbcode"><li>Wing_Zero|<ul class="bbcode"><li>Wing_Zero|'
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
  staredit_expand_encase_boxes_mode render
}

staredit_report_encase_boxes() {
  staredit_expand_encase_boxes_mode report
}

staredit_expand_encase_boxes_mode() {
  local mode="$1"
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

        collapse_block = substr(text, start, collapse_end - start + 1)
        rel_nested_content = index(collapse_block, "<div class=\"collapse_content\"")
        if (rel_nested_content) {
          content_start = start + rel_nested_content - 1
          content_end = find_matching_div(text, content_start)
          if (!content_end) {
            printf "%s", substr(text, start)
            exit
          }

          printf "%s", render_collapse_box(substr(text, start, content_start - start), substr(text, content_start, content_end - content_start + 1))
          pos = collapse_end + 1
          continue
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

        printf "%s", render_collapse_box(collapse_block, substr(text, content_start, content_end - content_start + 1))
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
      if (title == "Collapse Box") title = ""

      content = inner_div_html(content_block)
      sub(/^[[:space:]]*<br[[:space:]]*\/?>/, "", content)
      gsub(/[[:space:]]+$/, "", content)

      out = ""
      if (title != "") out = out "<h3>" title "</h3>"
      if (content != "") out = out content
      return out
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

# Canonicalises inline emphasis tags so the downstream underline
# normaliser only has to reason about <b>/<i>/<u>:
#   <B>/<I>/<U>             → <b>/<i>/<u>   (uppercase HTML 2.x leftovers)
#   <strong>/<STRONG>       → <b>
#   <em>                    → <i>
# The corpus does not use text-decoration:underline spans for underlining,
# so no span-depth tracking is needed here (decorative <span style="..."></span>
# wrappers are stripped earlier in the pipeline).
staredit_canonicalize_inline_tags() {
  sed -E '
    s#<B>#<b>#g
    s#</B>#</b>#g
    s#<I>#<i>#g
    s#</I>#</i>#g
    s#<U>#<u>#g
    s#</U>#</u>#g
    s#<[sS][tT][rR][oO][nN][gG]>#<b>#g
    s#</[sS][tT][rR][oO][nN][gG]>#</b>#g
    s#<em>#<i>#g
    s#</em>#</i>#g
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
  fetched_at="${3:-}"
  html="$(printf '%s' "$html" | staredit_normalize_text_bytes)"
  title="$(get_thread_title "$html" "$thread_id")"
  poll_json="$(parse_poll "$html")"

  # "Today"/"Yesterday" in post timestamps are relative to when the
  # source HTML was rendered by the server, i.e. when we last fetched
  # the page. Fall back to the converter's wall clock when the page
  # predates the fetched_at metadata.
  if [ -n "$fetched_at" ]; then
    today_iso="${fetched_at%%T*}"
  else
    today_iso="$(date +%Y-%m-%d)"
  fi
  yesterday_iso="$(date -d "$today_iso - 1 day" +%Y-%m-%d)"

  posts_json="$(echo "$html" | LC_ALL=C awk \
    -v today_iso="$today_iso" -v yesterday_iso="$yesterday_iso" '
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
      if (match(content, /<br><span class=\x27small gray italic\x27>Post has been edited ([0-9]+) time\(s\), last time on (([A-Za-z]+ [0-9]+ [0-9]+|Today|Yesterday), [0-9]+:[0-9]+ [ap]m) by ([^<]+)<\/span>$/, em)) {
        edit_count   = em[1] + 0
        edit_ts_orig = em[2]
        tail         = em[4]
        if (match(tail, /^([^.]+)\. Reason: (.+)$/, rm)) {
          edit_author = rm[1]
          edit_reason = rm[2]
          gsub(/[[:space:]]+$/, "", edit_reason)
        } else {
          edit_author = tail
          sub(/\.[[:space:]]*$/, "", edit_author)
        }
        edit_ts = parse_timestamp(edit_ts_orig)
        sub(/<br><span class=\x27small gray italic\x27>Post has been edited [0-9]+ time\(s\), last time on ([A-Za-z]+ [0-9]+ [0-9]+|Today|Yesterday), [0-9]+:[0-9]+ [ap]m by [^<]+<\/span>$/, "", content)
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

    function parse_timestamp(ts,    i, months, month_num, parts, date_part, time_part, dp, ymd, tp, ap, mon, day, year, hour, min, ampm) {
      split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", months, " ")
      for (i = 1; i <= 12; i++) month_num[months[i]] = i

      split(ts, parts, ",")
      date_part = parts[1]
      time_part = parts[2]

      if (date_part == "Today" || date_part == "Yesterday") {
        split(date_part == "Today" ? today_iso : yesterday_iso, ymd, "-")
        year = ymd[1] + 0
        mon  = ymd[2] + 0
        day  = ymd[3] + 0
      } else {
        split(date_part, dp, " ")
        mon  = month_num[dp[1]]
        day  = dp[2] + 0
        year = dp[3] + 0
      }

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
        avatar_url="$(staredit_normalize_avatar_url "$avatar_url" "$author_id" "$post_id")"

        # Extract attachments, then strip the attachment section from content
        attachments_json="$(printf '%s' "$content" | LC_ALL=C awk '
          /class="attachmentbox"/ {
	            if (filename != "") print filename "\x01" url "\x01" hits "\x01" size
	            filename = ""; url = ""; hits = ""; size = ""; in_attach = 1; next
          }
	          in_attach && match($0, /href="([^"]+)"[^>]*>([^<]+)<\/a>/, m) {
	            url = m[1]; filename = m[2]
	          }
          in_attach && match($0, /Hits: ([0-9]+) Size: ([^<]+)/, m) {
            hits = m[1]; size = m[2]; gsub(/[[:space:]]+$/, "", size)
          }
	          END { if (filename != "") print filename "\x01" url "\x01" hits "\x01" size }
	        ' | while IFS=$'\x01' read -r fname furl fhits fsize; do
	            filename_disk="$(asset_post_local_filename "$post_id" attachment "$furl" "$fname")"
	            jq -n --arg fn "$fname" --arg fd "$filename_disk" --arg u "$furl" --arg h "$fhits" --arg s "$fsize" \
	              '{"filename_orig": $fn, "filename_disk": $fd, "url": $u, "hits": ($h | tonumber), "size": $s}'
          done | jq -s '.')"

        content="$(printf '%s' "$content" | LC_ALL=C awk '/<b>Attachments:<\/b>/ { exit } { print }')"
        content="${content%$'\n'}"

        markdown="$(printf '%s' "$content" \
          | staredit_normalize_markdown_bytes \
          | staredit_pre_markdown_fixes "$post_id" \
          | unescape_html_tag_quotes \
          | staredit_strip_centering_divs \
          | staredit_expand_encase_boxes \
          | staredit_expand_trigger_boxes \
          | staredit_expand_collapse_boxes \
          | staredit_normalize_quote_names \
          | sed -e "s|<div class=\"progress_wrap\"><span class=\"progress_text\">Progress: \([0-9]*\)%</span><br><div class=\"progress_fill\" style=\"width:[0-9]*%\"></div></div>|Progress: \1%|g" \
                -e "s|<span style='[^']*'>||g" \
                -e "s|</span>||g" \
                -e 's/ class="image_clickable"//g' \
                -e 's/ id="image_clickable_[^"]*"//g' \
                -e 's|<div class="quote_name">Quote from <img[^>]*><a [^>]*>\([^<]*\)</a></div>|<div class="quote_name">Quote from \1</div>|g' \
                -e 's|<div class="quote_name">Quote from <a [^>]*>\([^<]*\)</a></div>|<div class="quote_name">Quote from \1</div>|g' \
                -e 's|<div class="quote_titleBox"><div class="quote_title"><div class="quote_nameBox"><div class="quote_name">Quote from \([^<]*\)</div></div></div></div>|<p><em>Quote from \1</em></p>|g' \
                -e 's|<div class="quote_titleBox"><div class="quote_title"><div class="quote_nameBox"><div class="quote_name">Quote</div></div></div></div>|<p><em>Quote</em></p>|g' \
                -e 's|<iframe class=\"youtube-player\" type=\"text/html\" width=\"[0-9]*\" height=\"[0-9]*\" src=\"https*\:\/\/www.youtube.com/embed/\([^"]*\)\" frameborder=\"[0-9]*\"></iframe>|<a href="https://www.youtube.com/watch?v=\1">YouTube</a>|g' \
          | staredit_canonicalize_inline_tags \
          | tidy_emphasis_tags \
          | sed -e 's|<br /><u>\([^<]*\)</u><br />|<br /><h2>\1</h2>|g' \
                -e 's|<br /><b><u>\([^<]*\)</u></b><br />|<br /><h2>\1</h2>|g' \
                -e 's|<br /><u><b>\([^<]*\)</b></u><br />|<br /><h2>\1</h2>|g' \
                -e 's|<br /><b><u>\([^<]*\)</b></u><br />|<br /><h2>\1</h2>|g' \
                -e 's|<br /><u><b>\([^<]*\)</u></b><br />|<br /><h2>\1</h2>|g' \
          | split_underline_at_line_breaks \
          | MARKUP_CONTEXT="post $post_id" normalize_underline_to_bold_italic \
          | sed -e 's|<div class="quote_box">|<blockquote>|g' \
                -e 's|<div class="quote_content">||g' \
                -e 's|</div></div>|</blockquote>|g' \
          | strip_link_image_attrs \
          | pandoc_convert html gfm \
          | staredit_post_markdown_fixes \
          | sed 's|<\(https\?://[^>]*\)>|[\1](\1)|g')"

        content_media_json="$(printf '%s' "$markdown" | extract_content_media_json)"

        # Use temp files for large fields to avoid ARG_MAX limits
        _cf="$(mktemp)" _mf="$(mktemp)"
        printf '%s' "$content"  > "$_cf"
        printf '%s' "$markdown" > "$_mf"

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
          --rawfile content    "$_cf"             \
          --rawfile markdown   "$_mf"             \
          --arg edit_count     "$edit_count"      \
          --arg edit_ts_orig   "$edit_ts_orig"    \
          --arg edit_ts        "$edit_ts"         \
          --arg edit_author    "$edit_author"     \
          --arg edit_reason    "$edit_reason"     \
          --argjson content_media "$content_media_json" \
          --argjson attachments "$attachments_json" \
          '{post: {id:$pid, num:$pnum, url:$purl},
            timestamp: {orig:$timestamp_orig, iso8601:$timestamp},
            author: {name:$author, profile_id:$author_id, rank:$rank, avatar_url:$avatar_url, signature:$signature},
            content: {orig:$content, markdown:$markdown, images:$content_media.images, links:$content_media.links,
              edited: (if $edit_author != "" then {count: ($edit_count | tonumber), timestamp: {orig: $edit_ts_orig, iso8601: $edit_ts}, editor: $edit_author, reason: (if $edit_reason != "" then $edit_reason else null end)} else null end),
              attachments: $attachments}}'

        rm -f "$_cf" "$_mf"
      done \
    | jq -s '.')"   # collect the stream of objects into an array

  jq -n \
    --arg  tid   "$thread_id" \
    --arg  title "$title"     \
    --argjson poll  "$poll_json"  \
    '{thread_id:$tid, title:$title, poll:$poll, posts: input}' <<< "$posts_json"
}
