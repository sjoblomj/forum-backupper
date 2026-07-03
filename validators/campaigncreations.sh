validator_prepare_html_for_post() {
  local post_id="$1"

  case "$post_id" in
    # Add validation-only overrides here when raw .content.orig text would
    # otherwise fail validation even though the produced markdown is acceptable.
    #
    # Example shape:
    # 12345)
    #   validator_prepare_html_for_post_default "$post_id" \
    #   | sed -e 's|old raw-html fragment|expected validation text|g'
    # ;;
    *)
      validator_prepare_html_for_post_default "$post_id"
    ;;
  esac \
  | sed -e 's|\[imgwh [0-9]*x[0-9]*\]<a href="\([^"]*\)" class="postlink">[^<]*</a>\[/imgwh\]|<img src="\1" />|g' \
        -e 's|\[imgwh [0-9]*x[0-9]*\]<*\([^\[>]*\)>*\[/imgwh\]|<img src="\1" />|g' \
  | LC_ALL=C perl -0e '
      local $/; my $s = <STDIN>;
      my (@stack, @kill);
      while ($s =~ m{<div\b[^>]*>|</div>}gc) {
        my ($tag, $start, $end) = ($&, $-[0], $+[0]);
        if ($tag eq "</div>") {
          my $opener = pop @stack;
          next unless $opener;
          push @kill, [$opener->[0], $opener->[1]], [$start, $end] if $opener->[2];
        } else {
          my $is_center = ($tag =~ m{\btext-align:center\b}) ? 1 : 0;
          push @stack, [$start, $end, $is_center];
        }
      }
      for my $k (sort { $b->[0] <=> $a->[0] } @kill) {
        substr($s, $k->[0], $k->[1] - $k->[0]) = "";
      }
      print $s;
    '
}
