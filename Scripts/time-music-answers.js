// SPDX-License-Identifier: GPL-3.0-only
// How long Music takes to answer the seven questions that one look of RateCue's asks. Questions only: nothing is played,
// paused or changed, and no name, title or identifier is printed or kept.
//
//   osascript -l JavaScript Scripts/time-music-answers.js [looks] [seconds between two looks]
//
// 600 looks, one a second, unless it is told otherwise: ten minutes. RateCue's look before a write has to be through
// within half a second, so by arithmetic no write comes about where each answer takes 0.072 seconds or more: the
// known failure `earlySlowAnswers 0` of the engineer's guide. This says how near Music on a Mac comes to that.
// macOS asks once whether osascript, or the program it is run from, may control Music.
function run(argv) {
  const looks = parseInt(argv[0] || '600', 10), between = parseFloat(argv[1] || '1');
  const now = () => $.NSProcessInfo.processInfo.systemUptime;
  const music = Application('Music');
  const whole = [], longest = [], slow = [];
  let failed = 0;
  const began = now();
  music.playerState();
  for (let i = 0; i < looks; i++) {
    const started = now();
    let most = 0, last = started;
    const asked = (answer) => { const t = now(); most = Math.max(most, t - last); last = t; return answer; };
    try {
      const track = music.currentTrack;
      asked(music.playerState()); asked(track.persistentID()); asked(music.playerPosition()); asked(track.sampleRate());
      asked(track.finish()); asked(track.persistentID()); asked(music.playerState());
      const took = now() - started;
      whole.push(took * 1000); longest.push(most * 1000);
      if (took >= 0.5 || most >= 0.072) slow.push(`${Math.round(started - began)} s: ${(took * 1000).toFixed(0)} ms, one answer ${(most * 1000).toFixed(0)} ms`);
    } catch (error) {
      failed += 1;
    }
    delay(between);
  }
  const at = (a, part) => a[Math.min(a.length - 1, Math.floor(a.length * part))].toFixed(1);
  const say = (name, a) => { a.sort((x, y) => x - y); return `${name}: middle ${at(a, 0.5)} ms, 90 % ${at(a, 0.9)}, 99 % ${at(a, 0.99)}, most ${a[a.length - 1].toFixed(1)}`; };
  const lines = [`${whole.length} looks in ${Math.round(now() - began)} s, ${failed} with no answer`];
  if (whole.length) {
    lines.push(say('seven answers', whole), say('the longest answer of a look', longest));
    lines.push(`looks of 500 ms or more, or with an answer of 72 ms or more: ${slow.length}`);
    for (const line of slow.slice(0, 40)) lines.push('  ' + line);
  }
  return lines.join('\n');
}
