# Created by Zehui Wu (吴泽荟) on 2026/12/8.

"""The earlier 1.x measured modal model, rendered the way that engine rendered it.

Kept as the reference mirror for the v2.7-v2.24 fitting work. The app now
plays ElectricPipaKit 2.0.0 (`clean.json`, a sum of 17-30 damped oscillators
per note) plus the final6 attack layer on its 44 measured anchors, so this
module no longer matches the shipped voice.

This was a transcription of the 1.x `PipaKitVoice` in Swift, so that the
parameters of a fitted string could be rendered outside the app and compared
with the recording they came from. Everything the app did to the partials had
to be here too, because leaving any of it out changes the sound enough to
matter:

    the two decay components run separately, each on its own time constant
    the high partials are softened at the attack and the softening relaxes
    the whole note has its own attack ramp
    a split partner is mixed in and the pair is normalised
    the residual layer is added on top, unchanged

The last one is why the residual was stored separately rather than being
folded into the partials: it is the part of the take that the partials cannot
carry, and it carries the room and the pick noise with it.
"""
import numpy as np

SR = 48000


def render_voice(preset, sample_rate=SR, seconds=6.0, velocity=1.0,
                  position=0.5, fitted_position=None, shift=1.0):
    """Render one string of the modal model, the way the app does.

    The parameters followed the 1.x `Core/KitResources/model.json` (retired in
    v2.25, kept in `.backups/kit1x-20261220/`):

        modes[i].amplitude        how loud the partial is
        modes[i].fast_fraction    how much of it starts on the fast decay
        modes[i].fast_tau         the fast decay constant, in seconds
        modes[i].slow_tau         the slow one
        modes[i].frequency_ratio  where the partial sits against the open string
        modes[i].phase            where in its cycle it starts
        modes[i].right_gain       how much of it reaches the right channel
        modes[i].right_phase      where in the right channel's cycle it starts
        modes[i].pair             the split partner, when it has one
    """
    n = int(seconds * sample_rate)
    t = np.arange(n) / sample_rate

    f0 = preset['frequency_hz']
    gain = preset['output_gain']
    calibration = preset['stereo_calibration']
    attack_seconds = preset['attack_seconds']
    attack_softening = preset['attack_softening']

    if fitted_position is None:
        fitted_position = 0.5

    # Where the pick lands, on the string's own scale: the conventional 0.5
    # maps onto the fitted spot and everything else scales with it.
    pluck = min(max(fitted_position * (min(max(position, 0.02), 0.98) / 0.5), 0.05), 0.95)

    # The pluck point weighs each partial by the node the pick leaves under
    # it. A pick parked on a node would ask for an unbounded boost, so the
    # weight is left at one there, and the stack is renormalised afterwards so
    # that moving the hand does not change the loudness. At the fitted spot
    # every weight is exactly one and the renormalisation is a no-op.
    weights = []
    weight_square_sum = 0.0
    for m in preset['modes']:
        k = max(1, int(round(m['frequency_ratio'])))
        measured = abs(np.sin(k * np.pi * fitted_position))
        if measured > 0.08:
            weight = min(abs(np.sin(k * np.pi * pluck)) / measured, 2.5)
        else:
            weight = 1.0
        weights.append(weight)
        weight_square_sum += weight * weight
    if weights:
        rms = np.sqrt(weight_square_sum / len(weights))
        if rms > 0.001 and abs(rms - 1) > 1e-9:
            weights = [w / rms for w in weights]

    attack_multiplier = np.exp(-1.0 / (sample_rate * attack_seconds))
    shelf_multiplier = np.exp(-1.0 / (sample_rate * 0.04))

    left = np.zeros(n)
    right = np.zeros(n)

    for m, weight in zip(preset['modes'], weights):
        base = f0 * m['frequency_ratio'] * shift
        pair = m.get('pair')
        q = (base / 2500.0) ** 2
        softening = attack_softening * q / (1 + q)
        pair_ratio = pair['ratio'] if pair else 0.0
        normalizer = 1.0 / np.sqrt(1.0 + pair_ratio * pair_ratio)

        fast = m['amplitude'] * m['fast_fraction']
        slow = m['amplitude'] * (1.0 - m['fast_fraction'])
        fast_mult = np.exp(-1.0 / (sample_rate * m['fast_tau']))
        slow_mult = np.exp(-1.0 / (sample_rate * m['slow_tau']))

        weight = weight

        phase = 2 * np.pi * base * t + m['phase']
        osc = np.cos(phase)
        osc_sin = np.sin(phase)

        r_gain = m['right_gain']
        r_cos = np.cos(m['right_phase'])
        r_sin = np.sin(m['right_phase'])

        if pair:
            split = pair['split_hz'] * shift
            pair_phase = 2 * np.pi * (base + split) * t + m['phase'] + pair['relative_phase']
            sec = np.cos(pair_phase)
            sec_sin = np.sin(pair_phase)
            sec_r_gain = pair.get('right_secondary_gain', 1.0)
            sec_r_cos = np.cos(pair.get('right_secondary_phase', 0.0))
            sec_r_sin = np.sin(pair.get('right_secondary_phase', 0.0))
        else:
            sec = sec_sin = None
            sec_r_gain = sec_r_cos = sec_r_sin = 0.0

        # The two decay components run separately, each on its own constant.
        fast_env = fast * fast_mult ** (t * sample_rate)
        slow_env = slow * slow_mult ** (t * sample_rate)
        envelope = (fast_env + slow_env)

        # The softening of the high partials relaxes over the first 40 ms.
        shelf_curve = shelf_multiplier ** (t * sample_rate)
        envelope = envelope * (1.0 - softening * shelf_curve) * normalizer * weight

        l = osc.copy()
        r = r_gain * (osc * r_cos - osc_sin * r_sin)
        if pair:
            l = l + pair_ratio * sec
            r = r + pair_ratio * sec_r_gain * (sec * sec_r_cos - sec_sin * sec_r_sin)

        left += envelope * l
        right += envelope * r

    # The note has its own attack ramp. It is applied to the partials only:
    # the residual layer is added after it, because the layer is the noise of
    # the take and the take had no ramp on it.
    #
    # The ramp is one sample at a time in the app: it starts at one and is
    # multiplied by its own factor every sample, so the value at sample n is
    # that factor to the power n.
    attack_curve = attack_multiplier ** (t * sample_rate)
    left = left * (1.0 - attack_curve)
    right = right * (1.0 - attack_curve)

    # The residual layer is added on top, unchanged.
    residual = preset.get('residual')
    if residual is not None:
        residual = np.asarray(residual, dtype=np.float64)
        count = min(n, len(residual) // 2)
        left[:count] += residual[:count * 2:2]
        right[:count] += residual[1:count * 2:2]

    # The output gain is applied last, after the ramp and the residual.
    gain = preset['output_gain'] * velocity
    left = left * gain
    right = right * gain

    right = calibration['right_multiplier'] * right + calibration['left_feed'] * left
    return left, right
