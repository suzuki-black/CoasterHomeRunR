/* pcm.h — 声(英語)を、ゲームを止めずにターボ R の内蔵 PCM で鳴らす(実体は pcm.s。仕組みはそちらの冒頭) */
#ifndef PCM_H_INC
#define PCM_H_INC
#include "engine.h"

extern u8 pcm_mode;          /* 0 = ふだん / 1 = 走査線割込みで鳴らしている */
extern u8 g_dbg_fire;        /* (調べ用)1 を書くと game.c が「FIRE」を鳴らす */
void pcm_fire(const u8 *p, u16 len);   /* p は声のモジュールの中。次の垂直帰線から鳴らす(鳴っていれば頭から差し替える) */
/* 声の番号(声のモジュールの並び。tools/gen_voice.sh)。重なったら後から鳴らしたほうで上書き */
/* VOICE_CROWD: OP の遊園地のガヤ(約 0.5 秒の輪を pcm.s の PCM_LOOPS 回くり返す)。VOICE_RAIL: 走行音の「ガタンゴトン」(1 周 0.6 秒を同じくくり返す)。
 * VOICE_RUN: 同じ走行音を長く(255 回)くり返す。面の始めと着地から鳴らし、敵が来たら(EV_DIR)止める。
 * VOICE_WATER: 筏が水をかき分ける「ザザザ」(2 面の湖の上だけ。RUN と同じく長くくり返し、敵が来たら止める) */
enum { VOICE_NONE, VOICE_FIRE, VOICE_AHEAD, VOICE_BEHIND, VOICE_WARNING, VOICE_KING, VOICE_CROWD, VOICE_RAIL, VOICE_RUN, VOICE_WATER };
void pcm_say(u8 voice);                /* 声を鳴らす(Fire! / Enemy ahead! / Enemy behind! / Warning! / 最後のボスの台詞 / ガヤ / 走行音) */
void pcm_stop(void);                   /* すぐ止めて、ふだんの割込みに戻す */

#endif
