/* scene.c — 場面のモジュール(マッパーのセグメント 10。ゲームの最中には動かない画面)
 *
 * エンディング・ゲームオーバー・隠しコンフィグ・SCREEN 3 の作り直し(vdp_init)。常駐部の置き場を空けるため、地形モジュールや
 * 音のモジュールと同じくページ2のモジュールにした(2026-10-23)。起動時に 1 回読み込み、常駐部の中継(sys.s の vdp_init・
 * ending_show・gameover_show・config_show)がページ2をこのセグメントにして呼び、元のセグメントに戻す。
 * ページ2で動くので、ステージのデータ(ゲームモジュール)は読めない(エンドロールの曲の番号は play が g_end_bgm へ写す)。
 * タイトルの絵の読み込み(title_show)はページ2を使うので常駐部のまま。初期値つきの変数は置けない。
 */
#include "game.h"
#include "hud.h"
#include "sound.h"
#include "pcm.h"

extern const u8 pal_fixed[], pal_title[];
extern u8 g_end_bgm;
extern Config g_cfg;
void scm_vdp_init(void);
static void rk_entry(void);

void scm_vdp_init(void)
{
    pcm_stop();                     /* VDP のレジスタを書き直すので、声(走査線割込み)を止めてふだんの割込みに戻す */
    static const u8 regs[] = {
        1, 0xA3,        /* 表示オフ、16K、M2(マルチカラー)、16×16、拡大 */
        0, 0x00,
        2, 0x04,        /* ネームテーブル 1000h */
        3, 0x00,
        4, 0x00,        /* パターンジェネレータ A */
        5, 0x28,        /* スプライトアトリビュート 1400h */
        6, 0x03,        /* スプライトパターン 1800h */
        7, 0x01,        /* 周辺色 = 1(黒) */
        8, 0x08,        /* 色 0 = 透明、スプライト表示 */
        9, 0x00,        /* 192 ライン、60Hz */
        10, 0x00, 11, 0x00, 14, 0x00,
        25, 0x00, 26, 0x00, 27, 0x00,
    };
    u8 i, r, c;
    for (i = 0; i < sizeof(regs); i += 2) vdp_wreg(regs[i], regs[i + 1]);
    vdp_set_write(0x0000);
    vdp_fill(0, 0x4000);
    xfer_invalidate();               /* 転送の写し(vdp.s)も捨てる */
    /* ネームテーブル: 行 r の値 = (r >> 2) * 32 + 列(仕様書 7.4) */
    vdp_set_write(0x1000);
    for (r = 0; r < 24; r++) {
        u8 row[32];
        for (c = 0; c < 32; c++) row[c] = (u8)((r >> 2) * 32 + c);
        vdp_out(row, 32);
    }
    vdp_set_write(0x1800);
    vdp_out(spr_patterns, SPR_PAT_BYTES);
    for (i = 0; i < 32; i += 4) g_spr_attr[i] = 209;
    g_spr_attr[32] = 208;
    vdp_set_write(0x1400);
    vdp_out(g_spr_attr, sizeof(g_spr_attr));
    vdp_set_palette(0, pal_fixed);   /* 0-8 に続けて 9-15 も書かれるので、この後に上書きする */
    set_stage_palette(pal_title);
    vdp_wreg(1, 0xEB);             /* 表示オン、垂直帰線割り込み */
}

/* エンディング(エンドロール。2026-10-25 ユーザーの指定で英語にし、クレジットを流す): SCREEN 1 に切り替え、BIOS のフォントで
 * 結びの文とスタッフのクレジットを下から上へ流す(VDP の縦スクロール R#23 で 1 ドットずつ。名前表は 1800h-1BFFh の 32 行を
 * 輪にして使い、画面に入る直前の行に次の文を書く)。流し終えたら PUSH SPACE KEY を点滅させて待ち、スペースでタイトルへ。
 * 流れている間にスペースを押すと最後まで飛ばす。曲はエンディングの曲をくり返す。
 * 文は 1 行おきに書く(続けて書くと行の間が狭すぎた)。結びの文は画面の真ん中でしばらく止め、文・スタッフ・THANK YOU の間は
 * 大きく空ける(余韻を出す。THANK YOU の画面にクレジットを残さない。2026-11-04 ユーザーの指定) */
#define ROLL_STEP 4                          /* 1 ドット流すティック数(1 秒に 15 ドット。2 だと速すぎた) */
#define ROLL_ROW(li) (24 + 2 * (li))         /* 文の li 行目を書く輪の行 */
#define STORY_Y (16 * 8)                     /* 結びの文(最初の行が輪の 24 行目)が画面の 8〜16 行目に来る位置 */
#define STORY_HOLD 240                       /* そこで止めるティック数(4 秒) */
static const char * const roll[] = {
    "The young man brought the",
    "village treasure back home.",
    "",
    "And the village went back",
    "to its peaceful days.",
    "", "", "", "", "", "",                  /* 文が画面の上へ抜けかけてからスタッフが入る */
    "COASTER HOME RUN",
    "",
    "- STAFF -",
    "",
    "ORIGINAL CONCEPT",
    "suzuki-black",
    "",
    "DIRECTION",
    "suzuki-black",
    "",
    "PROGRAM",
    "Claude Code (Anthropic Claude)",
    "",
    "GRAPHICS",
    "Claude Code (Anthropic Claude)",
    "",
    "MUSIC",
    "Claude Code (Anthropic Claude)",
    "",
    "SOUND EFFECTS",
    "Claude Code (Anthropic Claude)",
    "",
    "VOICES",
    "Flite (Carnegie Mellon Univ.)",
    "",
    "TITLE ILLUSTRATION",
    "Microsoft Copilot",
    "x Claude Code",
    "", "", "", "", "", "", "", "", "", "", "", "",   /* 12 行(画面で 25 行): スタッフが抜けて何も無い画面を挟んでから THANK YOU */
    "THANK YOU FOR PLAYING!",
    "",
    "\x01",                                  /* スコア */
    "(C) 2026 suzuki-black",
    "",
    "PUSH SPACE KEY",
};
#define ROLL_N (sizeof(roll) / sizeof(roll[0]))
static char roll_score[13];

/* 輪の行 k(0〜)に、文の (k - 24) / 2 行目(奇数の行と範囲の外は空白)を中央にそろえて書く。blank なら空白だけ */
static void roll_row(u16 k, u8 blank)
{
    u8 row[32], i, n;
    const char *t = "";
    i16 li = (i16)k - 24;
    if (!blank && li >= 0 && !(li & 1) && (li >>= 1) < (i16)ROLL_N) t = (roll[li][0] == 1) ? roll_score : roll[li];
    for (i = 0; i < 32; i++) row[i] = ' ';
    for (n = 0; t[n]; n++) ;
    for (i = 0; i < n; i++) row[(32 - n) / 2 + i] = (u8)t[i];
    vdp_set_write(0x1800 + (u16)(k & 31) * 32);
    vdp_out(row, 32);
}

void scm_ending(void)
{
    static const u8 regs[] = {
        1, 0xA2,        /* 表示オフ、16×16(スプライトは隠す) */
        0, 0x00,        /* GRAPHIC 1 */
        2, 0x06,        /* ネームテーブル 1800h */
        3, 0x80,        /* カラーテーブル 2000h */
        4, 0x00,        /* パターンジェネレータ 0000h */
        7, 0x01,        /* 背景 = 黒 */
        23, 0x00,       /* 縦スクロール */
    };
    const u16 y_end = (u16)(ROLL_ROW(ROLL_N - 1) - 16) * 8;   /* PUSH SPACE KEY が画面の 16 行目に来たら止める(THANK YOU から 6〜16 行目 = 真ん中) */
    u16 y = 0, t = 0, hold = 0;
    u8 i, k = 0, prev = 0xFF, in, d[5];
    u8 row[32];
    u16 sc = g_score;

    while (g_flip_req) wait_tick();
    for (i = 0; i < 32; i += 4) g_spr_attr[i] = 209;
    for (i = 0; i < sizeof(regs); i += 2) vdp_wreg(regs[i], regs[i + 1]);
    bios_font(BUF);
    {   /* 太字: 各行を 1 ドット右へずらして重ねる(BIOS のそのままのフォントは細い。2026-10-25 ユーザーの指定) */
        u8 *f = BUF;
        u16 j;
        for (j = 0; j < 2048; j++, f++) *f |= *f >> 1;
    }
    vdp_set_write(0x0000);
    vdp_out(BUF, 2048);
    for (i = 0; i < 32; i++) row[i] = 0x21;          /* 文字 = 白(2)、背景 = 黒(1)。8 文字ごとに 1 バイト */
    row[6] = row[7] = 0x61;                            /* 数字(30h-3Fh)は黄色 */
    vdp_set_write(0x2000);
    vdp_out(row, 32);
    vdp_set_write(0x1800);
    vdp_fill(0x20, 1024);
    vdp_set_write(0x1400);                             /* スプライトを出さない(形の表 1800h が名前の表と重なり、流す文字が形として出た) */
    vdp_fill(0xD0, 1);
    /* 「SCORE 224600」(内部は 1/10 なので末尾に 0) */
    do { d[k++] = (u8)('0' + sc % 10); sc /= 10; } while (sc);
    for (i = 0; i < 6; i++) roll_score[i] = "SCORE "[i];
    while (k) roll_score[i++] = (char)d[--k];
    if (g_score) roll_score[i++] = '0';
    roll_score[i] = 0;
    vdp_wreg(1, 0xE2);                                 /* 表示オン、垂直帰線割り込み */
    if (g_end_bgm) bgm_play(g_end_bgm);
    for (;;) {
        wait_tick();
        t++;
        in = input_raw();
        if ((in & IN_A) && !(prev & IN_A)) {
            if (y >= y_end) break;                     /* 流し終えていればタイトルへ */
            y = y_end;                                 /* 流れている間なら最後まで飛ばす */
            for (i = 0; i < 25; i++) roll_row((y >> 3) + i, 0);
            vdp_wreg(23, (u8)y);
        }
        prev = in;
        if (y < y_end) {
            if (y == STORY_Y && hold < STORY_HOLD) hold++;
            else if (!(t % ROLL_STEP)) {
                if (!(y & 7)) roll_row((y >> 3) + 24, 0);   /* 画面の下に入る直前の行に次の文を書く */
                y++;
                vdp_wreg(23, (u8)y);
            }
        } else if (!(t & 31)) {
            roll_row(ROLL_ROW(ROLL_N - 1), !(t & 32));      /* PUSH SPACE KEY の点滅 */
        }
    }
    bgm_stop();
    vdp_wreg(23, 0);
    scm_vdp_init();
    rk_entry();                          /* 5 位以内なら名前を入れてもらう */
}

/* ゲームオーバー(約 4 秒)。GAME OVER の点滅、COASTER BROKEN、最終スコア(内部は 1/10 なので末尾に 0)。
 */
void scm_gameover(void)
{
    u8 i, k = 0;
    char s[13], d[5];
    u16 sc = g_score;
    /* 「SCORE 300」のように、数字を詰めて全体を中央に(右詰めの欄だと間が空きすぎる) */
    do { d[k++] = (char)('0' + sc % 10); sc /= 10; } while (sc);
    for (i = 0; i < 6; i++) s[i] = "SCORE "[i];
    while (k) s[i++] = d[--k];
    if (g_score) s[i++] = '0';
    s[i] = 0;
    g_scene = 2;
    for (i = 0; i < 120; i++) {
        buf_fill(C_BLACK);
        if (i & 16) {
            text_center(4, "GAME", C_RED, 2);
            text_center(16, "OVER", C_RED, 2);
        }
        text_center(29, "COASTER BROKEN", C_YELLOW, 1);
        text_center(38, s, C_WHITE, 1);
        present();
    }
    rk_entry();                          /* 5 位以内なら名前を入れてもらう */
}

/* 耐久が 0 になったとき、止まった画面に CONTINUE? を重ねる。続けるなら耐久を満タンに、誘導弾を始めの数まで戻し、スコアを 0 にして 1 を返す。
 * 撃ち続けていた指で選ばないように、0.75 秒は入力を受けない */
/* 一時停止(F1。2026-11-24): 止まった画面に大きく PAUSE を重ね、もう一度 F1 を押すまで待つ(当時の MSX のゲームの F1 にならう)。
 *   曲は進めずに黙らせ(g_snd_hold。再開したら続きから)、内蔵 PCM の声・走行音はそこで切って戻さない。受付の音(SE_PAUSE)を鳴らす。
 *   止めている間に進んだ g_tick は戻す(6 面の会話や声の間隔など、g_tick の差で数えているものが進まないように)。
 *   ゲームのモジュールは空きが無いので、コンティニューの入口(scm_continue_call)を借りる: 耐久が 0 でないときに呼ばれたら一時停止。
 *   本体のポーズキーは CPU ごと止める仕組みで、ゲームからは見えない */
__sfr __at 0xA9 kb_row;                  /* PPI ポート B(キーボードの行の読み) */
__sfr __at 0xAA kb_sel;                  /* PPI ポート C(下位 4 ビット = 読む行) */
static u8 f1_down(void)
{
    kb_sel = (kb_sel & 0xF0) | 6;        /* 行 6: bit5 = F1 */
    return !(kb_row & 0x20);
}
static void scm_pause(void)
{
    u8 i;
    u16 t0 = g_tick;
    g_snd_hold = 1;
    pcm_stop();
    for (i = 0x20; i <= 0x28; i++) fm_write(i, 0);   /* FM の 9 音を離す */
    fm_write(0x0E, 0x20);                /* リズムを離す(リズムの形のまま) */
    psg_write(8, 0);                     /* 曲の PSG(ch A・B)を消す。ch C は受付の音 */
    psg_write(9, 0);
    se_play(SE_PAUSE);
    for (i = 0; i < 32; i += 4) g_spr_attr[i] = 209;   /* 照準や空のスプライトを文字に重ねない */
    g_color = C_BLACK; g_rx = 0; g_ry = 14; g_rw = 64; g_rh = 21;
    rect_fill();
    text_center(17, "PAUSE", C_WHITE, 3);
    present();
    while (f1_down()) wait_tick();       /* 押した F1 を離すまで */
    while (!f1_down()) wait_tick();      /* もう一度押すまで */
    while (f1_down()) wait_tick();       /* 離すまで(ゲームに戻ってすぐまた止まらないように) */
    g_snd_hold = 0;
    __critical { g_tick = t0; }
}

u8 scm_continue(void)
{
    char s[13];
    u8 i, in, edge, prev = 0xFF;
    u16 t0 = g_tick;
    if (life) { scm_pause(); return 1; }   /* 耐久が残っていれば一時停止の呼び出し(上) */
    if (!g_cont_left) return 0;
    for (i = 0; i < 10; i++) s[i] = "CONTINUE? "[i];
    if (g_cont_left >= 10) s[i++] = (char)('0' + g_cont_left / 10);
    s[i++] = (char)('0' + g_cont_left % 10);
    s[i] = 0;
    g_color = C_BLACK; g_rx = 6; g_ry = 12; g_rw = 52; g_rh = 18;
    rect_fill();
    for (i = 0; i < 32; i += 4) g_spr_attr[i] = 209;   /* 照準や空のスプライトを文字に重ねない */
    text_center(14, s, C_YELLOW, 1);
    text_center(23, "A YES  B NO", C_WHITE, 1);
    for (;;) {
        present();
        in = input_raw();
        edge = in & ~prev;
        prev = in;
        if ((u16)(g_tick - t0) < 45) continue;
        if (edge & (IN_A | IN_KEY_A)) break;
        if (edge & IN_B) return 0;
    }
    g_cont_left--;
    life = 8;
    if (mis_left < MIS_START) mis_left = MIS_START;
    g_score = 0;
    return 1;
}

/* ---------------------------------------------------------------------------
 * ハイスコア(2026-11-09): 上位 5 つの得点と 3 文字の名前。この場面のモジュールは起動時に 1 回しか読み込まないので、
 * 変数は電源を切るまで残る(カートリッジに電池で残す SRAM は無い)。
 *   rk_entry: ゲームオーバーとエンディングの最後に、得点が 5 位以内なら名前を入れてもらう
 *   scm_rank: タイトルで待っていると出すランキング(sys.s の rank_show から)
 * --------------------------------------------------------------------------- */
#define RK_N 5
static u16 rk_score[RK_N];               /* 得点(g_score と同じく表示の 1/10) */
static char rk_name[RK_N][4];            /* 3 文字 + 0 */
static u8 rk_ok;                         /* 初期値を入れたか(モジュールの変数は 0 で始まる) */
static const u16 rk_def_score[RK_N] = { 5000, 4000, 3000, 2000, 1000 };
static const char rk_def_name[] = "SBKCLDMSXFMPPCM";
static const char * const rk_ord[RK_N] = { "1ST", "2ND", "3RD", "4TH", "5TH" };
static const char rk_cs[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-!?";   /* 名前に使える字(ブロックの字にある物) */
#define RK_CS_N (sizeof(rk_cs) - 1)

static void rk_init(void)
{
    u8 i, j;
    if (rk_ok) return;
    rk_ok = 1;
    for (i = 0; i < RK_N; i++) {
        rk_score[i] = rk_def_score[i];
        for (j = 0; j < 3; j++) rk_name[i][j] = rk_def_name[i * 3 + j];
    }
}

/* 順位・得点(末尾の 0 は文字で)を 1 行に。name が 0 なら名前は書かない */
static void rk_line(u8 i, i8 y, u8 c, const char *name)
{
    text_draw(4, y, rk_ord[i], c, 1);
    num_draw(18, y, rk_score[i], 5, c);
    text_draw(38, y, "0", c, 1);
    if (name) text_draw(46, y, name, c, 1);
}

/* ランキングを len ティック見せる。hi の行(0xFF = 無し)は点滅させる。スペース(A)で 1 を返す */
static u8 rk_view(u8 hi, u16 len)
{
    u16 t0 = g_tick;
    u8 i, in, prev = 0xFF;
    while ((u16)(g_tick - t0) < len) {
        buf_fill(C_BLACK);
        text_center(3, "HIGH SCORES", C_YELLOW, 1);
        for (i = 0; i < RK_N; i++) {
            u8 c = (i == 0) ? C_ORANGE : (i & 1) ? C_CYAN : C_WHITE;
            if (i == hi && (g_tick & 16)) continue;
            rk_line(i, (i8)(13 + i * 7), c, rk_name[i]);
        }
        present();
        in = input_raw();
        if ((in & IN_A) && !(prev & IN_A)) return 1;
        prev = in;
    }
    return 0;
}

u8 scm_rank(void)
{
    rk_init();
    return rk_view(0xFF, 360);
}

/* 得点が 5 位以内なら、名前を入れてもらってランキングに入れる。上下で字を変え(押し続けると送る)、A で次の字、B で 1 字戻る。
 * 撃ち続けていた指で決めないように、0.75 秒は入力を受けない */
static void rk_entry(void)
{
    u8 r, i, pos = 0, in, edge, prev = 0xFF, hold = 0;
    u8 ci[3];
    char nm[2];
    u16 t0 = g_tick;
    rk_init();
    for (r = 0; r < RK_N && g_score <= rk_score[r]; r++) ;
    if (r == RK_N) return;
    bgm_play(SONG_NAMEENTRY);            /* 木琴の曲(src/sound/songs.mml)。この後のランキングまで */
    for (i = RK_N - 1; i > r; i--) {
        rk_score[i] = rk_score[i - 1];
        rk_name[i][0] = rk_name[i - 1][0]; rk_name[i][1] = rk_name[i - 1][1]; rk_name[i][2] = rk_name[i - 1][2];
    }
    rk_score[r] = g_score;
    ci[0] = ci[1] = ci[2] = 0;
    nm[1] = 0;
    for (;;) {
        buf_fill(C_BLACK);
        text_center(3, "NEW RECORD!", C_YELLOW, 1);
        rk_line(r, 11, C_WHITE, 0);
        text_center(20, "ENTER YOUR NAME", C_CYAN, 1);
        for (i = 0; i < 3; i++) {        /* 2 倍の字(幅 6)を 8 ドットおきに。入れている字は点滅させ、下に線を引く */
            if (i > pos) break;
            if (i == pos && (g_tick & 16)) continue;
            nm[0] = rk_cs[ci[i]];
            text_draw((i8)(21 + i * 8), 28, nm, (i == pos) ? C_YELLOW : C_WHITE, 2);
        }
        g_rx = 21 + pos * 8; g_ry = 39; g_rw = 6; g_rh = 1; g_color = C_YELLOW;
        rect_fill();
        text_center(43, "A:OK  B:BACK", C_WHITE, 1);
        present();
        in = input_raw();
        edge = in & ~prev;
        prev = in;
        if ((u16)(g_tick - t0) < 45) continue;
        if (edge & (IN_UP | IN_DOWN)) hold = 0;
        else if (in & (IN_UP | IN_DOWN)) {
            if (++hold >= 10) { hold = 7; edge |= in & (IN_UP | IN_DOWN); }
        }
        if (edge & IN_UP) { ci[pos] = (ci[pos] + 1 < RK_CS_N) ? ci[pos] + 1 : 0; se_play(SE_TALLY); }
        if (edge & IN_DOWN) { ci[pos] = ci[pos] ? ci[pos] - 1 : RK_CS_N - 1; se_play(SE_TALLY); }
        if (edge & IN_A) {
            se_play(SE_LOCK);
            if (pos == 2) break;
            pos++;
        } else if ((edge & IN_B) && pos) pos--;
    }
    for (i = 0; i < 3; i++) rk_name[r][i] = rk_cs[ci[i]];
    rk_view(r, 240);
    bgm_stop();
}

/* 項目: 名前、最小、最大、値の名前(0 = 数字で出す) */
enum { CF_DAMAGE, CF_GOD, CF_STAGE, CF_LIFE, CF_ONESHOT, CF_ROUTE, CF_EASY, CF_FPS, CF_XFER, CF_CONT, CF_COUNT };
static const char * const cf_name[CF_COUNT] = {
    "DAMAGE", "NO DAMAGE", "STAGE", "LIFE", "ONE SHOT", "ROUTE", "EASY", "FPS", "XFER", "CONTINUE",
};
static const u8 cf_min[CF_COUNT] = { 1, 0, 1, 1, 0, 0, 0, 0, 0, 0 };
static const u8 cf_max[CF_COUNT] = { 8, 1, STAGE_COUNT, 8, 1, 2, 2, 1, 1, 99 };
static const char * const v_onoff[] = { "OFF", "ON" };
static const char * const v_route[] = { "FREE", "LEFT", "RIGHT" };
static const char * const v_easy[]  = { "STAGE", "ON", "OFF" };
static const char * const v_xfer[]  = { "AUTO", "R800" };

static u8 *cf_val(u8 i)
{
    return &((u8 *)&g_cfg)[i];
}

void scm_config(void)
{
    u8 sel = 0, i, prev = 0xFF, in, edge, top;
    u8 *v;
    for (;;) {
        buf_fill(C_BLACK);
        top = (sel > 8) ? sel - 8 : 0;                   /* 画面に入るのは 9 項目。下の項目を選ぶと 1 行ずつ送る */
        for (i = top; i < top + 9; i++) {
            /* 9 項目 × 5 行で画面いっぱい(行の間が空かないので、選んでいない項目は白と水色を交互に) */
            u8 y = 2 + (i - top) * 5, c = (i == sel) ? C_YELLOW : (i & 1) ? C_CYAN : C_WHITE;
            const char *s = 0;
            v = cf_val(i);
            text_draw(2, (i8)y, cf_name[i], c, 1);
            if (i == CF_GOD || i == CF_ONESHOT || i == CF_FPS) s = v_onoff[*v];
            else if (i == CF_ROUTE) s = v_route[*v];
            else if (i == CF_EASY) s = v_easy[*v];
            else if (i == CF_XFER) s = v_xfer[*v];
            if (s) text_draw(42, (i8)y, s, c, 1);
            else num_draw(42, (i8)y, *v, (i == CF_CONT) ? 2 : 1, c);
        }
        present();
        in = input_raw();
        edge = in & ~prev;
        prev = in;
        v = cf_val(sel);
        if (edge & IN_UP) sel = sel ? sel - 1 : CF_COUNT - 1;
        if (edge & IN_DOWN) sel = (sel + 1 < CF_COUNT) ? sel + 1 : 0;
        if ((edge & IN_LEFT) && *v > cf_min[sel]) (*v)--;
        if ((edge & IN_RIGHT) && *v < cf_max[sel]) (*v)++;
        if (edge & IN_A) {
            g_z80x = g_z80x_ok && !g_cfg.xfer;   /* 転送のしかた(vdp.s の vdp_xfer) */
            return;
        }
    }
}
