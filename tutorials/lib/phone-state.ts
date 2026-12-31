/** Makes the phone fit for recording: no notifications, a plain status bar, visible taps. Puts it all back after. */
import type { Phone } from './phone';

const SETTINGS = [
  ['system', 'show_touches', '1'],
  ['global', 'stay_on_while_plugged_in', '3'],
  ['global', 'sysui_demo_allowed', '1'],
] as const;

export async function prepare(phone: Phone): Promise<() => Promise<void>> {
  const before: [string, string, string][] = [];
  for (const [space, key] of [...SETTINGS, ['global', 'zen_mode']]) {
    before.push([space, key, (await phone.shell(`settings get ${space} ${key}`)).trim()]);
  }
  // Without Location switched on, the app gets no position, not even the pretend one.
  const locationWasOn = (await phone.shell('cmd location is-location-enabled')).trim() === 'true';
  if (!locationWasOn) await phone.shell('cmd location set-location-enabled true');
  for (const [space, key, value] of SETTINGS) await phone.shell(`settings put ${space} ${key} ${value}`);
  await phone.shell('cmd notification set_dnd priority');
  const demo = (command: string) => phone.shell(`am broadcast -a com.android.systemui.demo -e command ${command}`);
  await demo('enter');
  await demo('clock -e hhmm 0900');
  await demo('notifications -e visible false');
  await demo('battery -e level 100 -e plugged false');

  return async () => {
    if (!locationWasOn) await phone.shell('cmd location set-location-enabled false').catch(() => {});
    await demo('exit').catch(() => {});
    const zen = before.find(([, key]) => key === 'zen_mode')![2];
    await phone.shell(`cmd notification set_dnd ${['off', 'priority', 'none', 'alarms'][Number(zen)] ?? 'off'}`).catch(() => {});
    for (const [space, key, value] of before.filter(([, key]) => key !== 'zen_mode')) {
      await phone.shell(value === 'null' ? `settings delete ${space} ${key}` : `settings put ${space} ${key} ${value}`).catch(() => {});
    }
  };
}
