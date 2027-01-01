import {toolLabel, stateText, subtitle, readable, formatDuration, projectName, environmentFolders, environmentId, environmentNames, sessionFolder, sortSessions, truncate, taskIdFromOutput, taskKind, backgroundTasks, inBackground, backgroundActivity, backgroundSince, interruptedAt, withInterruption} from './activity.mjs';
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
// a session started from a desktop app environment is called after it, not its folder
eq(projectName({cwd: '/a/b'}, 'My Env'), 'My Env'); eq(projectName({cwd: '/a/b'}, null), 'b');
eq([...environmentNames({byAccount: {
  a1: {presets: [{id: 'e1', name: ' My Env ', target: {cwd: '/a/b'}}, {id: 'e2', name: ''}, {name: 'no id'}, null], builtIns: {local: {}}},
  a2: {presets: [{id: 'e3', name: 'Other'}]}, a3: {}, a4: null}})], [['builtin_local', 'This computer'], ['e1', 'My Env'], ['e3', 'Other']], 'environments');
for (const bad of [null, {}, [], 'x', {byAccount: null}, {byAccount: {a: {presets: 'x'}}}]) eq([...environmentNames(bad).keys()], ['builtin_local'], 'bad presets');
// no environment and no folder picked: "This computer"; a picked folder keeps its name
const scratch = '/h/.config/Claude/scratch-workspaces/a/o/scratch-2026-12-24-93ae6d';
eq(environmentId({cwd: scratch, envScopeId: 'builtin_local', startedFromEnvironmentId: null}), 'builtin_local');
eq(environmentId({cwd: scratch, envScopeId: 'e1', startedFromEnvironmentId: 'e1'}), 'e1');
eq(environmentId({cwd: '/h/api', envScopeId: 'builtin_local', startedFromEnvironmentId: null}), null);
eq(environmentId({cwd: scratch}), null); eq(environmentId({}), null);
// no environment picked: the one made for just the session's folder, the last used of several
const env = (name, cwd, lastUsedAt, target = {}) => ({id: name, name, lastUsedAt, target: {kind: 'local', cwd, ...target}});
eq([...environmentFolders({byAccount: {
  a1: {presets: [env(' Engine ', '/h/engine/', 5), env('Old', '/h/engine', 2), env('Game', '/h/game', 9, {additionalFolders: ['/h/engine']}),
    env('Empty', '', 1), env('Remote', '/h/ssh', 1, {kind: 'ssh'}), env('', '/h/x', 1), {name: 'no target'}, null]},
  a2: {presets: [env('Api', '/h/api', undefined, {additionalFolders: []})]}, a3: null}})], [['/h/engine', 'Engine'], ['/h/api', 'Api']], 'environment folders');
for (const bad of [null, {}, [], 'x', {byAccount: null}, {byAccount: {a: {presets: 'x'}}}]) eq([...environmentFolders(bad)], [], 'bad presets');
// a session in a git worktree belongs to the folder it was opened on
eq(sessionFolder({cwd: '/h/engine/.claude/worktrees/work-1', originCwd: '/h/engine/'}), '/h/engine');
eq(sessionFolder({cwd: '/h/api'}), '/h/api'); eq(sessionFolder({originCwd: '', cwd: '/'}), '/'); eq(sessionFolder({}), null);
eq(truncate('abcdef', 4), 'abc…');
const S = (id, state, since) => ({session_id: id, cwd: '/' + id, state, state_since: since});
eq(sortSessions([S('i1','idle',1), S('w1','working',5), S('i2','idle',9), S('w2','working',2), S('q','waiting',3)]).map(s=>s.session_id),
   ['q','w2','w1','i2','i1'], 'sort');
eq(sortSessions([S('a','idle',1), S('b','idle',1)], s => ({a: 'Zoo', b: 'Art'})[s.session_id]).map(s=>s.session_id), ['b','a'], 'ties by name');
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
// background tasks
eq(stateText({state: 'idle', background: [{id: 'b1'}]}, true), 'in background'); eq(stateText({state: 'idle', background: []}, false), 'idle');
eq(stateText({state: 'working', tool: 'Bash', background: [{id: 'b1'}]}, false), 'running command');
eq(taskIdFromOutput('/tmp/claude-1000/-home-me-p/s-1/tasks/b6bi7xa8s.output', 's-1'), 'b6bi7xa8s');
eq(taskIdFromOutput('/tmp/claude-1000/-home-me-p/s-2/tasks/b6bi7xa8s.output', 's-1'), null);
eq(taskIdFromOutput('socket:[3044]', 's-1'), null); eq(taskIdFromOutput(null, 's-1'), null);
eq(taskKind({kind: 'agent'}), 'Agent'); eq(taskKind({kind: 'monitor'}), 'Monitor'); eq(taskKind({kind: '?'}), 'Command');
const rec = [{id: 'bA', kind: 'command', label: 'Tests', started_at: 20}, {id: 'bGone', kind: 'command', label: 'Old', started_at: 5},
             {id: 'a1', kind: 'agent', label: 'Review', started_at: 10}, {id: 'bM', kind: 'monitor', label: 'Log', started_at: 30}];
const ids = ts => ts.map(t => `${t.id}/${t.kind}/${t.label}`);
// working: an unrecorded process is a foreground command
eq(ids(backgroundTasks(rec, ['bM', 'bA', 'bX', 'bA'], false)), ['a1/agent/Review', 'bA/command/Tests', 'bM/monitor/Log'], 'bg working');
// idle with a subagent: its foreground commands look the same, so still not listed
eq(ids(backgroundTasks(rec, ['bA', 'bX'], true)), ['a1/agent/Review', 'bA/command/Tests'], 'bg idle agent');
// idle, nothing recorded (started before the hook update): every live command is background
eq(ids(backgroundTasks([], ['bX'], true)), ['bX/command/'], 'bg idle unrecorded');
eq(backgroundTasks([], [], true), []);
const bgS = background => ({state: 'idle', state_since: 99, background});
eq(inBackground(bgS([{id: 'b'}])), true); eq(inBackground(bgS([])), false); eq(inBackground({state: 'working', background: [{id: 'b'}]}), false);
eq(backgroundActivity(bgS([{kind: 'command'}])), 'Background command'); eq(backgroundActivity(bgS([{kind: 'agent'}])), 'Background agent');
eq(backgroundActivity(bgS([{kind: 'agent'}, {kind: 'command'}, {kind: 'monitor'}])), '3 background tasks');
eq(backgroundSince(bgS([{started_at: 50}, {started_at: 20}, {started_at: null}])), 20); eq(backgroundSince(bgS([{started_at: null}])), 99);
console.log(process.exitCode ? 'TESTS FAILED' : 'all pure-module tests passed');
// interrupted turns (no hook event): read from the end of the transcript
const J = o => JSON.stringify(o);
const userText = (t, ts, extra = {}) => J({type: 'user', timestamp: ts, message: {role: 'user', content: [{type: 'text', text: t}]}, ...extra});
const asst = ts => J({type: 'assistant', timestamp: ts, message: {content: [{type: 'text', text: 'ok'}]}});
const T0 = '2026-12-13T10:17:48.307Z', T0ms = Date.parse(T0);
eq(interruptedAt(['cut line"}', asst('2026-12-13T10:17:40Z'), userText('[Request interrupted by user]', T0), J({type: 'data-flow-records'}), ''].join('\n')), T0ms, 'interrupt last');
eq(interruptedAt([userText('[Request interrupted by user for tool use]', T0)].join('\n')), T0ms, 'tool-use interrupt');
eq(interruptedAt([userText('[Request interrupted by user]', T0), asst('2026-12-13T10:18:00Z')].join('\n')), null, 'continued after');
eq(interruptedAt([userText('[Request interrupted by user]', T0), userText('next prompt', '2026-12-13T10:18:00Z')].join('\n')), null, 'new prompt');
eq(interruptedAt([userText('[Request interrupted by user]', T0), asst('2026-12-13T10:18:00Z'), userText('[Request interrupted by user]', T0, {isSidechain: true})].join('\n')), null, 'sidechain skipped');
eq(interruptedAt(J({type: 'user', timestamp: T0, message: {content: '[Request interrupted by user]'}})), T0ms, 'string content');
eq(interruptedAt(''), null); eq(interruptedAt(undefined), null);
const W = {state: 'working', state_since: 100, turn_started_at: Math.floor(T0ms / 1000) - 60, tool: 'Bash', message: ''};
eq(withInterruption(W, T0ms), {...W, state: 'idle', state_since: Math.floor(T0ms / 1000), tool: '', message: '', interrupted: true}, 'interrupted -> idle');
eq(withInterruption(W, null), W); eq(withInterruption({...W, state: 'idle'}, T0ms).interrupted, undefined);
eq(withInterruption({...W, turn_started_at: Math.floor(T0ms / 1000)}, T0ms), {...W, turn_started_at: Math.floor(T0ms / 1000)}, 'same second as the new prompt');
eq(withInterruption({...W, turn_started_at: null}, T0ms).state, 'working');
eq(withInterruption({...W, state: 'waiting'}, T0ms).state, 'idle', 'waiting interrupted');
