#pragma header

#define A_GPU 1
#define A_GLSL 1
#define FSR_RCAS_F 1
#define FSR_RCAS_PASSTHROUGH_ALPHA 1
#import <engine/ffx_a.txt>

uniform float sharpness;
uniform vec2 activeSize;

AF4 FsrRcasLoadF(ASU2 p) {
 ivec2 pixel = clamp(ivec2(p), ivec2(0), ivec2(activeSize) - 1);
 vec4 color = texelFetch(bitmap, pixel, 0);
 // RCAS sharpens color while alpha remains the reconstructed center coverage.
 if (color.a > 0.0) color.rgb /= color.a;
 return color;
}
void FsrRcasInputF(inout AF1 r, inout AF1 g, inout AF1 b) {}

#import <engine/ffx_fsr1.txt>

void main() {
 uvec4 con;
 FsrRcasCon(con, sharpness);
 uvec2 pixel = uvec2(clamp(floor(openfl_TextureCoordv * openfl_TextureSize), vec2(0.0), activeSize - 1.0));
 vec4 color;
 FsrRcasF(color.r, color.g, color.b, color.a, pixel, con);
 color.rgb = clamp(color.rgb, vec3(0.0), vec3(1.0)) * color.a;
 if (color.a > 0.0 && openfl_HasColorTransform) {
  color.rgb /= color.a;
  color = clamp(openfl_ColorOffsetv + color * vec4(openfl_ColorMultiplierv.rgb, 1.0), 0.0, 1.0);
  color.rgb *= color.a;
 }
 gl_FragColor = color * openfl_Alphav;
}
