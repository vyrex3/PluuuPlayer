// Pluuu Player: schärft nach dem Hochrechnen behutsam nach.
// Wo schon viel Kontrast ist, wirkt es schwächer. So entstehen keine hellen Ränder.

//!HOOK SCALED
//!BIND HOOKED
//!DESC Pluuu Nachschärfen

#define STAERKE 0.13

vec4 hook() {
    vec4 color = HOOKED_texOff(vec2(0.0, 0.0));
    vec3 up = HOOKED_texOff(vec2(0.0, -1.0)).rgb;
    vec3 down = HOOKED_texOff(vec2(0.0, 1.0)).rgb;
    vec3 left = HOOKED_texOff(vec2(-1.0, 0.0)).rgb;
    vec3 right = HOOKED_texOff(vec2(1.0, 0.0)).rgb;
    vec3 darkest = min(color.rgb, min(min(up, down), min(left, right)));
    vec3 brightest = max(color.rgb, max(max(up, down), max(left, right)));
    vec3 room = sqrt(clamp(min(darkest, 1.0 - brightest) / max(brightest, vec3(0.0001)), 0.0, 1.0));
    vec3 weight = room * -STAERKE;
    color.rgb = clamp((color.rgb + (up + down + left + right) * weight) / (1.0 + 4.0 * weight), 0.0, 1.0);
    return color;
}
