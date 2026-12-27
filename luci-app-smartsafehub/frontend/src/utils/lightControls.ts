import type { JarbisDevice, JarbisLightState } from '../types/jarbis';

type OptionalLightControl = 'color' | 'color_temperature';

/**
 * Jarbis lists the same capabilities for every Tasmota bulb, so a verified
 * status reply without the field is also evidence that the bulb lacks it.
 * An unanswered bulb keeps the listed controls.
 */
export function supportsLightControl(
  device: Pick<JarbisDevice, 'capabilities'>,
  state: JarbisLightState | undefined,
  control: OptionalLightControl,
): boolean {
  const listed = device.capabilities ?? [];
  if (listed.length > 0 && !listed.includes(control)) return false;
  if (state?.observed !== true) return true;
  return (control === 'color' ? state.color : state.colorTemperature) !== null;
}
