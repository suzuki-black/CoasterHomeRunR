# record_show.tcl — 「魅せる」通しのプレイ動画を撮る自動操作(docs/魅せるプレイ動画の依頼.md)
#
#   TH_NOI=build/engine.noi TH_OUT=<ログの出力先> [SHOW_AVI=<AVI のパス>] [SHOW_NAME=YOU] [SHOW_ROUTE="L R L"] [SHOW_REC=1] [SHOW_GOD=1] \
#     [SHOW_STAGE=n SHOW_STOP_M=m SHOW_DEBUG=1](調べ用: n 面から始め、m で止め、0.25 秒ごとの様子をログへ) \
#     openmsx -setting <設定のコピー> -machine My_FS-A1ST_512K -carta build/TrolleyHomeRun.rom -romtype ASCII8 -script record_show.tcl
#
# 電源を入れた MSX の起動画面 → タイトル → オープニング(飛ばさない)→ 1〜6 面 → エンディング(飛ばさない)→ 名前入れ → ランキングまで、人が遊んだように見える
# 操作で通す。SHOW_REC=1 なら音を出したまま openMSX の record で AVI に撮り、ランキングの後のタイトルで止める。
# SHOW_REC=0(既定)は録らずに音を消して速く回す試走(動きとログの確かめ用)。
# 決まり(依頼書の 3 章):
#   ・照準は書き換えで瞬間移動させず、毎フレーム(after frame)少しずつ動かす(遠くは速く、近くは遅く、少し行き過ぎて戻る)
#   ・敵は出てから約 1 秒泳がせてから撃つ(近すぎれば先に撃つ)。近くまで来た敵弾は何より先に撃ち落とす
#   ・警告(攻撃の来る向き)が出たら、少し見せてから振り向く(A を離して M)
#   ・誘導弾: 各面で 1 回、雑魚の波 3 体がそろったら照準で掃いて 3 体ロックし、A を押したまま M で続けて撃つ(残りが 4 発以上のとき)。
#     あとは中ボス・ボスに撃つ
#   ・分岐(1・3・5 面)は SHOW_ROUTE の側の看板の獣人に照準を合わせ、少し置いてから撃つ
#   ・ボスは攻撃を見せてから攻める。最後のボスは台詞が終わるまで照準を動かさない
#   ・耐久が減ったらログに出す(SHOW_GOD=1 なら 8 に戻す。既定は戻さない)。2 面の岩棚の弓兵は画面の外から矢を撃つので、
#     そこは避けられない(2026-11-28 作者と相談して、動画では当たるままにした)
#   ・エンドロールは押さずに最後まで流し、名前を 1 文字ずつ入れて、ランキングを見せる
# ログ($TH_OUT/show.txt)の時刻は録画の頭からの秒(チャプター表に使う)。
# 変数・手続きの名前は openMSX の設定や Tcl の命令と重ねない(::mode は openMSX の設定、scan は Tcl の命令だった)。

set out_dir $::env(TH_OUT)
set ::rec [expr {[info exists ::env(SHOW_REC)] && $::env(SHOW_REC) eq "1"}]
set ::name [expr {[info exists ::env(SHOW_NAME)] ? $::env(SHOW_NAME) : "YOU"}]
set ::route [expr {[info exists ::env(SHOW_ROUTE)] ? $::env(SHOW_ROUTE) : "L R L"}]
set ::f [open [file join $out_dir show.txt] w]
fconfigure $::f -encoding utf-8
array set ::syms {}
set fh [open $::env(TH_NOI) r]
foreach line [split [read $fh] "\n"] { if {[regexp {^DEF (\S+) 0x([0-9A-Fa-f]+)} $line -> n h]} { set ::syms($n) [expr {"0x$h"}] } }
close $fh
proc sym {n} { return $::syms($n) }
proc peek8 {a} { debug read memory $a }
proc peek16 {a} { expr {[peek8 $a] | ([peek8 [expr {$a + 1}]] << 8)} }
proc poke16 {a v} { debug write memory $a [expr {$v & 255}]; debug write memory [expr {$a + 1}] [expr {($v >> 8) & 255}] }
set EN 0xBC80                            ;# ゲームモジュールの en[](どの面も同じ番地。build/game*.noi)
set EN_SIZE 25                           ;# Enemy の大きさ(game.c)
set mute [expr {$::rec ? "off" : "on"}]
set throttle off

# ---- 敵の種類(game.h の ET_) ----
set ::T_SHOT  {10 11 12}                 ;# 岩・矢・魔法弾(撃ち落とせる)
set ::T_ITEM  {7 8 13 20}                ;# 宝箱・救急箱・木箱の救急箱・誘導弾の箱
set ::T_BOSS  {6 9 14 15 16 17 22 24}    ;# 中ボス・ボス
set ::T_SIGN  {18 19}                    ;# 分岐の看板(L・R)
array set ::TNAME {6 "中ボス 大猿人の親方" 9 "洞窟の主" 14 "湖の主" 24 "大ナマズ人" 15 "森の番人" 22 "大ダコ人" 16 "祭りの山車" 17 "亜人の王"}
proc is {t l} { expr {[lsearch -exact $l $t] >= 0} }

proc now {} { machine_info time }
set ::t0 [now]                           ;# 録画の頭(タイトルが出たところで決め直す)
proc ts {} { set s [expr {[now] - $::t0}]; format "%d:%05.2f" [expr {int($s) / 60}] [expr {fmod($s, 60)}] }
proc log {msg} { puts $::f "[ts]  $msg"; flush $::f }

# ---- キー(押している時間を持つ) ----
proc key {row mask on} { if {$on} { keymatrixdown $row $mask } else { keymatrixup $row $mask } }
proc tap {row mask {d 0.09}} { keymatrixdown $row $mask; after time $d [list keymatrixup $row $mask] }
set ::a_on 0
proc fire_key {on} { if {$on != $::a_on} { key 8 0x01 $on; set ::a_on $on } }

# ---- 照準(人の手の速さで動かす)----
set ::ax 128.0; set ::ay 84.0; set ::vx 0.0; set ::vy 0.0; set ::vmax 4.5; set ::kgain 0.16
proc aim_step {tx ty} {
    # 目標へ寄せる速さ = ずれ × ::kgain(遠くは速く、近くは遅く)を、少し遅れて追う(わずかに行き過ぎる)。1 フレーム ::vmax ドットまで
    foreach c {x y} {
        set p [set ::a$c]; set v [set ::v$c]; set t [set t$c]
        set w [expr {($t - $p) * $::kgain}]
        if {$w > $::vmax} { set w $::vmax } elseif {$w < -$::vmax} { set w -$::vmax }
        set v [expr {$v + ($w - $v) * 0.45}]
        set p [expr {$p + $v}]
        set ::a$c $p; set ::v$c $v
    }
    if {$::ax < 0} { set ::ax 0 } elseif {$::ax > 255} { set ::ax 255 }
    if {$::ay < 0} { set ::ay 0 } elseif {$::ay > 183} { set ::ay 183 }
    poke16 [sym _aim_x] [expr {int($::ax)}]
    poke16 [sym _aim_y] [expr {int($::ay)}]
}
# 動く相手は、画面の上の動き(::vel)を見て少し先(0.12 秒)を狙う
proc lead {id cx cy} {
    lassign [expr {[info exists ::vel($id)] ? $::vel($id) : {0 0}}] vx vy
    list [expr {$cx + $vx * 0.12}] [expr {$cy + $vy * 0.12}]
}
proc aim_hold {} { poke16 [sym _aim_x] [expr {int($::ax)}]; poke16 [sym _aim_y] [expr {int($::ay)}] }
# 照準がその敵の矩形のどれかに乗っているか(ゲームの aim_scan と同じ: ブロック単位で x0 <= x < x1、y0 <= y < y1)
proc on {id} {
    if {![info exists ::rects($id)]} { return 0 }
    set bx [expr {int($::ax) >> 2}]; set by [expr {int($::ay) >> 2}]
    foreach r $::rects($id) { lassign $r x0 y0 x1 y1; if {$bx >= $x0 && $bx < $x1 && $by >= $y0 && $by < $y1} { return 1 } }
    return 0
}

# ---- 画面の敵(当たり判定の表 hits から)----
# ::obj(id) = {type x0 y0 x1 y1 z}(いちばん大きい矩形と、いちばん手前の z)、::rects(id) = その敵の矩形すべて
# 表は描くたびに作り直されるので、描き終えて転送する所(vdp_xfer)でだけ読む(途中で読むと空の表を読み、照準が行き来した)
# 敵の表 en はページ 2(ゲームモジュール)にあり、地形を描く間などは別のモジュールに替わっているので、ここで写しを取る(::enb)
set ::enb {}
proc en8 {i off} { lindex $::enb [expr {$i * $::EN_SIZE + $off}] }
proc en16 {i off} { expr {[en8 $i $off] | ([en8 $i [expr {$off + 1}]] << 8)} }
proc hits_scan {} {
    if {[peek8 [sym _g_scene]] != 1} return
    binary scan [debug read_block memory $::EN [expr {14 * $::EN_SIZE}]] cu* ::enb
    array unset ::obj
    array unset ::rects
    set n [peek8 [sym _n_hits]]
    set ::nh $n
    if {$n == 0} return
    binary scan [debug read_block memory [sym _hits] [expr {$n * 7}]] cu* b
    for {set i 0} {$i < $n} {incr i} {
        set k [expr {$i * 7}]
        lassign [lrange $b $k [expr {$k + 6}]] x0 y0 x1 y1 zl zh id
        set z [expr {$zl | ($zh << 8)}]; if {$z >= 32768} { incr z -65536 }
        if {$id >= 14} continue
        set t [en8 $id 0]
        if {$t == 0} continue
        # 狙う所は、その敵のいちばん大きい矩形(胴体)。まとめた範囲の真ん中だと、脚の間などの隙間を狙って外した
        lappend ::rects($id) [list $x0 $y0 $x1 $y1]
        set ar [expr {($x1 - $x0) * ($y1 - $y0)}]
        if {[info exists ::obj($id)]} {
            lassign $::obj($id) ot ox0 oy0 ox1 oy1 oz
            if {$ar > ($ox1 - $ox0) * ($oy1 - $oy0)} { set ::obj($id) [list $t $x0 $y0 $x1 $y1 [expr {min($z,$oz)}]] } else { lset ::obj($id) 5 [expr {min($z,$oz)}] }
        } else { set ::obj($id) [list $t $x0 $y0 $x1 $y1 $z] }
    }
    # 画面の上の動き(ドット/秒)。描いたフレームどうしで求める(先読みに使う)
    set n [now]
    foreach id [array names ::obj] {
        lassign [center [lrange $::obj($id) 1 4]] cx cy
        if {[info exists ::pc($id)]} {
            lassign $::pc($id) px py pt
            set dt [expr {$n - $pt}]
            if {$dt > 0.01 && $dt < 0.3} { set ::vel($id) [list [expr {($cx - $px) / $dt}] [expr {($cy - $py) / $dt}]] } else { set ::vel($id) {0 0} }
        } else { set ::vel($id) {0 0} }
        set ::pc($id) [list $cx $cy $n]
    }
}
# 出てからの時間(id と種類の組で数える。0.5 秒見えなければ忘れる)
proc age {id t} {
    set k "$id:$t"
    if {![info exists ::seen($k)]} { set ::seen($k) [now] }
    set ::last($k) [now]
    expr {[now] - $::seen($k)}
}
proc forget {} {
    foreach k [array names ::last] { if {[now] - $::last($k) > 0.5} { unset ::last($k); unset ::seen($k) } }
}
# (調べ用)生きている敵の 種類・状態・位置(カメラ空間ではなく en の c)
proc en_dump {} {
    if {!$::dbg || $::enb eq ""} { return "" }
    set s ""
    for {set i 0} {$i < 14} {incr i} {
        set t [en8 $i 0]
        if {!$t} continue
        append s " $i:t$t s[en8 $i 1] ds[expr {(([en16 $i 8] - [peek16 [sym _cam_s]] + 32768) & 0xFFFF) - 32768}]"
    }
    return $s
}
proc center {r} { lassign $r x0 y0 x1 y1; list [expr {($x0 + $x1) * 2}] [expr {($y0 + $y1) * 2}] }

# 撃ってよいか(泳がせる時間・近さ)
proc ready {id t z a} {
    if {[is $t $::T_SHOT]} { return [expr {$z < 1900 || $a > 2.5}] }
    if {[is $t $::T_ITEM]} { return [expr {$a > 0.7}] }
    if {[is $t $::T_BOSS]} { return [expr {$a > ($t == 17 ? 5.6 : 3.5)}] }   ;# 最後のボスは台詞(5 秒)が終わったらすぐ(体当たりしてくるので早く倒す)
    if {[is $t $::T_SIGN]} { return 0 }
    if {$t == 4 || $t == 5} { return [expr {$a > 0.25}] }   ;# 弓兵・魔法を撃つ敵は見えたらすぐ(画面の端の岩棚にいて、外へ出ると見えない所から矢を撃つ)
    if {[en8 $id 1] == 2 || [en8 $id 1] == 6} { return 1 }   ;# 攻撃してきた(状態 2)・つかんできた(6)ら泳がせない
    expr {($a > 1.0 && $z < 4600) || $z < 1700 || $a > 2.6}
}

# ---- 状態 ----
set ::scene -1; set ::stage 0; set ::life 8; set ::hits_n 0
set ::god [expr {[info exists ::env(SHOW_GOD)] && $::env(SHOW_GOD) eq "1"}]
set ::warn_t 0; set ::turn_until 0
set ::bmode play                          ;# play / sweep(誘導弾の掃き)/ salvo(撃つ)
set ::sweep_used 0; set ::boss_mis {}
set ::sign_t 0; set ::sign_done 0
set ::boss_on 0
set ::end_state 0
set ::tgt -
set ::nh 0
set ::foe_max 0; set ::foe_now 0
set ::dbg [expr {[info exists ::env(SHOW_DEBUG)] && $::env(SHOW_DEBUG) eq "1"}]
set ::dbg_t 0
set ::stop_m [expr {[info exists ::env(SHOW_STOP_M)] ? $::env(SHOW_STOP_M) : 0}]

proc frame {} {
    set sc [peek8 [sym _g_scene]]
    if {$sc != $::scene} { scene_change $sc }
    if {$sc == 1} { play } elseif {$::a_on} { fire_key 0 }
    if {$sc == 3} { ending }
    if {$::end_state == 4 && $sc == 0} { finish; return }
    after frame frame
}
proc scene_change {sc} {
    log [format "scene %d → %d  score=%d0 life=%d" $::scene $sc [peek16 [sym _g_score]] [peek8 [sym _life]]]
    if {$sc == 3} { log "== エンディング" }
    set ::scene $sc
}

proc play {} {
    set st [peek8 [sym _g_stage]]
    if {$st != $::stage} {
        set ::stage $st; set ::sweep_used 0; set ::sign_done 0; set ::sign_t 0; set ::bmode play
        if {$st > 1} { log "  (前の面で同時に見えた雑魚は最大 $::foe_max 体)" }
        set ::foe_max 0
        log "== STAGE $st"
    }
    set m [expr {[peek16 [sym _cam_s]] / 64.0}]
    # 耐久: 減ったらログに出す。無敵(SHOW_GOD=1)なら 8 に戻す(既定は戻さない: 戻すとゲージが勝手に満タンに戻って不自然に映る)
    set l [peek8 [sym _life]]
    if {$l < $::life} { incr ::hits_n; log [format "被弾 %d 回目(%.1fm、耐久 %d)%s" $::hits_n $m $l [en_dump]] }
    if {$::god && $l < 8} { debug write memory [sym _life] 8; set l 8 }
    set ::life $l
    # オープニング(1 面の 84m まで)は操作しない
    if {$st == 1 && $m < 84} { aim_hold; return }
    forget
    if {$::stop_m && $m >= $::stop_m} { log "SHOW_STOP_M で止める"; close $::f; exit }
    if {$::dbg && [now] - $::dbg_t > 0.25} {
        set ::dbg_t [now]
        set l {}
        foreach id [lsort -integer [array names ::obj]] { lassign $::obj($id) t x0 y0 x1 y1 z; lappend l "$id:t$t z$z \[$x0,$y0-$x1,$y1\] a[format %.1f [age $id $t]] s[en8 $id 1]" }
        log [format "  %.1fm aim(%d,%d) v(%.1f,%.1f) A=%d dir=%d fc=%d nh=%d w=%s tgt=%s | %s" $m [expr {int($::ax)}] [expr {int($::ay)}] $::vx $::vy $::a_on [peek8 [sym _attack_dir]] [peek8 [sym _facing]] $::nh [warn [peek8 [sym _facing]]] $::tgt [join $l {  }]][en_dump]
    }
    # ボスの出入り
    set bt -1
    foreach id [array names ::obj] { set t [lindex $::obj($id) 0]; if {[is $t $::T_BOSS]} { set bt $t } }
    set b [peek8 [sym _boss_alive]]
    if {$b && !$::boss_on && $bt >= 0} { set ::boss_on $bt; log "== ボス: $::TNAME($bt)" }
    if {!$b && $::boss_on} { log "ボスを倒した: $::TNAME($::boss_on)"; set ::boss_on 0 }
    # 最後のボスの台詞の間は照準を動かさない(現れてから 5 秒)
    if {$bt == 17} {
        foreach id [array names ::obj] { if {[lindex $::obj($id) 0] == 17} { set a [age $id 17] } }
        if {$a < 5.5} { fire_key 0; aim_hold; return }
    }
    # 振り向き(画面の警告 ENEMY BEHIND! / AHEAD! が出ている間)
    set fc [peek8 [sym _facing]]
    if {[now] < $::turn_until} { fire_key 0; aim_hold; return }
    if {[warn $fc]} {
        if {!$::warn_t} { set ::warn_t [now] }
        if {[now] - $::warn_t > 0.9 && $::bmode eq "play"} {
            fire_key 0
            after time 0.08 [list tap 4 0x04]
            set ::turn_until [expr {[now] + 0.75}]
            set ::warn_t 0
            log [format "振り向く(%s)%.1fm" [expr {$fc ? "前へ" : "後ろへ"}] $m]
            return
        }
    } else { set ::warn_t 0 }
    if {$::bmode eq "sweep"} { sweep; return }
    if {$::bmode eq "salvo"} {
        # 撃っている間も照準を相手に乗せたまま(次のロックがかかるように)
        if {[info exists ::salvo_id] && $::salvo_id ne "" && [info exists ::obj($::salvo_id)]} { lassign [center [lrange $::obj($::salvo_id) 1 4]] cx cy; aim_step $cx $cy } else { aim_hold }
        return
    }
    choose $m
}

# 画面の警告と同じ判定(game.c の draw_hud と foe_side_w): 台本の向き(attack_dir)にまだ敵がいればその向き、
# いなければ残っている敵の向き。後ろの敵は、浮いている敵・ボス・追ってくる敵だけを数える。向いている側と逆なら 1
set ::T_HOVER {2 5 23}
proc warn {fc} {
    set d [peek8 [sym _attack_dir]]
    set want [expr {$d == 2 ? -1 : $d == 1 ? 1 : 0}]
    if {!$want} { return 0 }
    set cs [peek16 [sym _cam_s]]
    set r 0
    if {$::enb eq ""} { return 0 }
    for {set i 0} {$i < 14} {incr i} {
        set t [en8 $i 0]
        if {$t == 0 || [is $t $::T_ITEM] || [is $t $::T_SIGN]} continue
        set st [en8 $i 1]
        if {$st == 4} continue
        set ds [expr {([en16 $i 8] - $cs) & 0xFFFF}]
        set sd [expr {$ds >= 32768 ? -1 : 1}]
        if {$sd < 0 && ![is $t $::T_HOVER] && ![is $t $::T_BOSS] && $st != 5} continue
        set r $sd
        if {$r == $want} break
    }
    expr {($r < 0 && !$fc) || ($r > 0 && $fc)}
}

# 狙う相手を選んで照準を寄せ、撃つ
proc choose {m} {
    set want [lindex $::route [expr {$::stage == 1 ? 0 : $::stage == 3 ? 1 : 2}]]
    set wt [expr {$want eq "L" ? 18 : 19}]
    set best ""; set bk 99999; set track ""; set tk 99999; set sign ""; set foes {}
    set ::foe_now 0
    foreach id [array names ::obj] {
        lassign $::obj($id) t x0 y0 x1 y1 z
        set a [age $id $t]
        set r [list $x0 $y0 $x1 $y1]
        if {[is $t $::T_SIGN]} {
            if {$t == $wt && !$::sign_done && [lsearch {1 3 5} $::stage] >= 0} { set sign [list $id $r] }
            continue
        }
        if {[is $t $::T_SHOT]} {
            if {[ready $id $t $z $a]} { set k [expr {$z - 100000}]; if {$k < $bk} { set bk $k; set best [list $id $t $r] } }
            continue
        }
        if {![is $t $::T_BOSS] && ![is $t $::T_ITEM] && $a > 0.2} { lappend foes [list $id $r $x0] }
        if {![is $t $::T_BOSS] && ![is $t $::T_ITEM]} { incr ::foe_now }
        if {[ready $id $t $z $a]} {
            # 近い順。箱は少し後回し、画面の真ん中に近いほど先
            lassign [center $r] cx cy
            # 弓兵・魔法の敵は先に。攻撃している(状態 2)・つかんでいる(6)ザコはボスより先(大ダコ人の足に叩かれた)
            set es [en8 $id 1]
            set k [expr {$z + abs($cx - 128) * 6 + ([is $t $::T_ITEM] ? 600 : 0) - (($t == 4 || $t == 5) ? 3000 : 0) - ((($es == 2 || $es == 6) && ![is $t $::T_BOSS]) ? 6000 : 0)}]
            if {$k < $bk} { set bk $k; set best [list $id $t $r] }
        } else {
            set k $z
            if {$k < $tk} { set tk $k; set track [list $id $t $r] }
        }
    }
    if {$::foe_now > $::foe_max} { set ::foe_max $::foe_now }
    # 誘導弾: 各面 1 回、ボスのいない所で、雑魚の波 3 体がそろったら 3 体を掃いてロックする(敵弾が迫っていないとき)。
    # 雑魚 1〜2 体に使うと見せ場にならず、残りの弾も中ボス・ボスに回らない(2026-11-28 作者の指摘)。雑魚は 3 体ずつの波で
    # 出るので、同時に見えるのは最大 3 体(4 体はそろわない)。ボスの分(2 発)を残すため、残りが 4 発以上のときだけ
    set ml [peek8 [sym _mis_left]]
    if {!$::sweep_used && !$::boss_on && $ml >= 4 && [llength $foes] >= 3 && [apart [lrange $foes 0 2]] && ($best eq "" || ![is [lindex $best 1] $::T_SHOT])} {
        set ::sweep_list [lrange [lsort -integer -index 2 $foes] 0 2]
        set ::sweep_i 0; set ::sweep_t [now]; set ::sweep_in 0; set ::bmode sweep; set ::sweep_used 1; unset -nocomplain ::salvo_id
        log [format "誘導弾: %d 体を掃いてロック(%.1fm)" [llength $::sweep_list] $m]
        fire_key 0
        return
    }
    # 分岐の看板: 選ぶ側に照準を合わせ、0.8 秒置いてから撃つ
    if {$sign ne "" && ($best eq "" || ![is [lindex $best 1] $::T_SHOT])} {
        lassign $sign id r
        lassign [center $r] cx cy
        aim_step $cx $cy
        if {[on $id]} {
            if {!$::sign_t} { set ::sign_t [now] }
            if {[now] - $::sign_t > 0.8} { fire_key 1; if {![info exists ::sign_logged]} { set ::sign_logged 1; log "分岐の看板 $want を撃つ" } } else { fire_key 0 }
        } else { fire_key 0 }
        return
    }
    if {$::sign_t && $sign eq ""} { set ::sign_done 1; set ::sign_t 0; unset -nocomplain ::sign_logged }
    set ::tgt [expr {$best ne "" ? "fire:[lindex $best 0]" : $track ne "" ? "track:[lindex $track 0]" : "-"}]
    if {$best ne ""} {
        lassign $best id t r
        set sh [expr {[is $t $::T_SHOT] || $t == 4 || $t == 5}]
        set ::vmax [expr {$sh ? 9.0 : 4.5}]; set ::kgain [expr {$sh ? 0.3 : 0.16}]
        lassign [center $r] cx cy
        lassign [lead $id $cx $cy] lx ly
        aim_step $lx $ly
        set in [on $id]
        fire_key $in
        # ボスに誘導弾(ボスごとに 1 回、2 発まで。最後のボスには残り全部)
        set ml [peek8 [sym _mis_left]]
        if {[is $t $::T_BOSS] && $in && [lsearch $::boss_mis $t] < 0 && $ml >= 1} {
            lappend ::boss_mis $t
            set ::salvo_id $id
            set n [expr {$t == 17 ? $ml : min($ml, 2)}]   ;# 最後のボスには残り全部
            log "誘導弾: ボスに $n 発"
            salvo $n 0.75
        }
        return
    }
    fire_key 0
    set ::vmax 4.5; set ::kgain 0.16
    if {$track ne ""} {
        lassign [center [lindex $track 2]] cx cy
        lassign [lead [lindex $track 0] $cx $cy] cx cy
        aim_step $cx $cy
    } else {
        aim_step 128 84
    }
}

# 照準を外しておく所: 敵の矩形に乗っていない、空のあたりの点
proc free_spot {} {
    foreach p {{128 16} {48 16} {208 16} {128 40} {24 40} {232 40}} {
        lassign $p x y
        set bx [expr {$x >> 2}]; set by [expr {$y >> 2}]; set hit 0
        foreach id [array names ::rects] { foreach r $::rects($id) { lassign $r x0 y0 x1 y1; if {$bx >= $x0 && $bx < $x1 && $by >= $y0 && $by < $y1} { set hit 1 } } }
        if {!$hit} { return $p }
    }
    return {128 16}
}
# 敵どうしが画面の上で重なっていないか(ゲームは照準の下のいちばん手前の敵だけをロックするので、重なった奥の敵にはロックがかからない)
proc apart {l} {
    for {set i 0} {$i < [llength $l]} {incr i} {
        for {set j [expr {$i + 1}]} {$j < [llength $l]} {incr j} {
            foreach ra $::rects([lindex $l $i 0]) {
                lassign $ra a0 b0 a1 b1
                foreach rb $::rects([lindex $l $j 0]) {
                    lassign $rb c0 d0 c1 d1
                    if {$a0 < $c1 && $c0 < $a1 && $b0 < $d1 && $d0 < $b1} { return 0 }
                }
            }
        }
    }
    return 1
}
# 掃いてロック: 並べた敵の真ん中へ順に照準を寄せ、0.2 秒重ねたら次へ(1 体 2.5 秒で諦める)。済んだら撃つ
proc sweep {} {
    if {$::sweep_i >= [llength $::sweep_list]} {
        # 撃つ前に照準を敵のいない所へ外す(A で出るふつうの弾が、ロックした敵を先に倒してロックが消えた)
        if {![info exists ::sweep_off]} { set ::sweep_off [free_spot]; set ::sweep_off_t [now] }
        lassign $::sweep_off fx fy
        aim_step $fx $fy
        if {[now] - $::sweep_off_t > 0.35} { unset ::sweep_off; set ::salvo_id ""; salvo [llength $::sweep_list] 0.3 }
        return
    }
    lassign [lindex $::sweep_list $::sweep_i] id r0 x
    if {[info exists ::obj($id)]} { set r [lrange $::obj($id) 1 4] } else { set r "" }
    if {$r eq "" || [now] - $::sweep_t > 2.5} { incr ::sweep_i; set ::sweep_t [now]; set ::sweep_in 0; return }
    lassign [center $r] cx cy
    aim_step $cx $cy
    if {[on $id]} {
        if {!$::sweep_in} { set ::sweep_in [now] }
        if {[now] - $::sweep_in > 0.2} { incr ::sweep_i; set ::sweep_t [now]; set ::sweep_in 0 }
    } else { set ::sweep_in 0 }
}
# A を押したまま M を n 回(gap 秒おき)。撃てた数は弾の残りの減りで確かめてログに出す。
# 1 体の敵には、飛んでいる誘導弾が当たるまで次のロックがかからないので、ボスには当たるのを待って(0.75 秒)次を撃つ
proc salvo {n gap} {
    set ::bmode salvo
    set ::salvo_ml [peek8 [sym _mis_left]]
    fire_key 1
    for {set i 0} {$i < $n} {incr i} { after time [expr {0.15 + $i * $gap}] [list tap 4 0x04 0.1] }
    after time [expr {0.15 + $n * $gap + 0.1}] [list salvo_end $n]
}
proc salvo_end {n} {
    set k [expr {$::salvo_ml - [peek8 [sym _mis_left]]}]
    if {$k != $n} { log "  撃てたのは $k 発(残り [peek8 [sym _mis_left]])" }
    set ::bmode play
}

# ---- エンディング: 流し終えて止まったら(縦スクロールが 6 秒変わらない)スペース、名前を 1 文字ずつ入れる ----
proc ending {} {
    switch $::end_state {
        0 {
            set y [debug read {VDP regs} 23]
            if {![info exists ::ey] || $y != $::ey} { set ::ey $y; set ::ey_t [now] }
            if {$y > 0 && [now] - $::ey_t > 6.0} {   ;# 結びの文で 4 秒止まる(STORY_HOLD)ので、6 秒動かなければ流し終えた
                set ::end_state 1
                log "エンドロールが流れ終わった: スペース"
                tap 8 0x01 0.12
                after time 2.5 name_entry
            }
        }
    }
}
proc name_entry {} {
    log "== 名前入れ($::name)"
    set ::end_state 2
    set cs "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-!?"
    set t 0.0
    foreach ch [split $::name ""] {
        set k [string first $ch $cs]
        set n [string length $cs]
        # 近い向きで回す(上 = 次の字、下 = 前の字。A から始まる)
        if {$k <= $n - $k} { set row 0x20; set c $k } else { set row 0x40; set c [expr {$n - $k}] }
        for {set i 0} {$i < $c} {incr i} { after time [expr {$t + $i * 0.2}] [list tap 8 $row 0.08] }
        set t [expr {$t + $c * 0.2 + 0.7}]
        after time $t [list tap 8 0x01 0.1]
        set t [expr {$t + 0.8}]
    }
    after time $t { log "== ランキング"; set ::end_state 4 }
}

proc finish {} {
    after time 1.0 {
        if {$::rec} { record stop }
        log "おわり(録画を止めた)  被弾 $::hits_n 回  score=[peek16 [sym _g_score]]0"
        close $::f
        exit
    }
    set ::end_state 5
}

# ---- 録画は電源を入れたところ(MSX の起動画面)から。タイトルが出たら 4 秒見せてスペース ----
proc start {} {
    if {[debug read {S1990 regs} 6] == 0 && [peek8 [sym _g_scene]] == 0 && [peek16 [sym _g_tick]] > 60 && [peek16 [sym _g_tick]] < 3600} {
        if {[info exists ::env(SHOW_STAGE)]} { debug write memory [expr {[sym _g_cfg] + 2}] $::env(SHOW_STAGE) }   ;# (調べ用)始める面
        log "== タイトル"
        after time 4.0 { tap 8 0x01 0.12; log "スペースで始める" }
        after time 4.5 frame
        return
    }
    after time 0.2 start
}
debug set_bp [sym _vdp_xfer] {} hits_scan
# 録画は最初のフレームが出てから始める(読み込んだ直後は画面の描き手がまだ無く、record start が失敗してスクリプトが止まった)
after frame {
    set ::t0 [now]
    if {$::rec} { record start $::env(SHOW_AVI) }
    log "== 電源を入れる(録画の頭)"
    after time 1.0 start
}
