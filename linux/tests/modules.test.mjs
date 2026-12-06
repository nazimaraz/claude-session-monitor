import {toolLabel, stateText, subtitle, readable, formatDuration, projectName, sortSessions, truncate} from './activity.mjs';
import {colorHex, badgeHex, textOn, BADGE_COLORS, COLORS} from './colors.mjs';
import {panelIconPath, PANEL_ICONS} from './icons.mjs';
import {ANIMATIONS, animationInfo, drawFrame} from './animations.mjs';
const eq = (a, b, m='') => { if (JSON.stringify(a) !== JSON.stringify(b)) { console.error('FAIL', m, JSON.stringify(a), '!==', JSON.stringify(b)); process.exitCode = 1; } };
eq(toolLabel(''), 'Thinking'); eq(toolLabel('Bash'), 'Running command');
eq(toolLabel('mcp__github__search'), 'Using github'); eq(toolLabel('Whatever'), 'Using tool');
eq(stateText({state: 'working', tool: 'Edit'}, false), 'editing'); eq(stateText({state: 'idle'}, true), 'finished');
eq(subtitle({state: 'waiting', message: 'm', last_prompt: 'p'}), 'm');
eq(subtitle({state: 'idle', last_prompt: '<pasted_content>x</pasted_content>'}), 'x');
eq(formatDuration(5), '5s'); eq(formatDuration(372), '6m 12s'); eq(formatDuration(3900), '1h 05m');
eq(readable('<pasted_content id="1">hello</pasted_content>  world'), 'hello world', 'readable');
eq(readable('keep <div> tag'), 'keep <div> tag'); eq(readable('<task-notification> <task-id>b9</task-id>'), ''); eq(readable('cut <pasted_con'), 'cut');
eq(projectName({cwd: '/a/b/'}), 'b'); eq(projectName({cwd: ''}), '(unknown)');
eq(truncate('abcdef', 4), 'abc…');
const S = (id, state, since) => ({session_id: id, cwd: '/' + id, state, state_since: since});
eq(sortSessions([S('i1','idle',1), S('w1','working',5), S('i2','idle',9), S('w2','working',2), S('q','waiting',3)]).map(s=>s.session_id),
   ['q','w2','w1','i2','i1'], 'sort');
eq(colorHex('system'), null); eq(colorHex('custom', {custom: '#abcdef'}), '#ABCDEF'); eq(colorHex('accent', {accent: 'green'}), '#3A944A');
eq(badgeHex('system', 'finished'), '#0A84FF'); eq(textOn('#FFD60A'), '#000000'); eq(textOn('#0A84FF'), '#FFFFFF');
eq(BADGE_COLORS.length, 10); eq(COLORS.length, 12);
eq(panelIconPath('/e', 'brain', true), '/e/icons/csm-brain-active-symbolic.svg'); eq(panelIconPath('/e', 'nope'), '/e/icons/csm-code-symbolic.svg');
eq(PANEL_ICONS.length, 9); eq(ANIMATIONS.length, 7);
// draw every frame of every style with a recording fake context
for (const [id] of ANIMATIONS) {
  const info = animationInfo(id);
  for (let i = 0; i < info.count; i++) {
    let ops = 0;
    const cr = new Proxy({}, {get: () => () => { ops++; }});
    drawFrame(cr, id, i, () => {});
    if (ops === 0) { console.error('FAIL no drawing', id, i); process.exitCode = 1; }
  }
}
eq(animationInfo('robot').count, 8); eq(animationInfo('spinner').interval, 0.08); eq(animationInfo('dots').width, 18);
console.log(process.exitCode ? 'TESTS FAILED' : 'all pure-module tests passed');
