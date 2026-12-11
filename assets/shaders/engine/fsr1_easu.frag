#pragma header

#define A_GPU 1
#define A_GLSL 1
#import <engine/ffx_a.txt>

uniform vec2 activeSize;

// GLSL 3.30 equivalent of textureGather, with the same component ordering.
AF4 FsrEasuGather(AF2 p, int channel) {
 ivec2 base = ivec2(floor(p * openfl_TextureSize - 0.5));
 ivec2 hi = ivec2(activeSize) - 1;
 return vec4(
  texelFetch(bitmap, clamp(base + ivec2(0,1), ivec2(0), hi), 0)[channel],
  texelFetch(bitmap, clamp(base + ivec2(1,1), ivec2(0), hi), 0)[channel],
  texelFetch(bitmap, clamp(base + ivec2(1,0), ivec2(0), hi), 0)[channel],
  texelFetch(bitmap, clamp(base, ivec2(0), hi), 0)[channel]);
}
AF4 FsrEasuRF(AF2 p) { return FsrEasuGather(p, 0); }
AF4 FsrEasuGF(AF2 p) { return FsrEasuGather(p, 1); }
AF4 FsrEasuBF(AF2 p) { return FsrEasuGather(p, 2); }
AF4 FsrEasuAF(AF2 p) { return FsrEasuGather(p, 3); }

#import <engine/ffx_fsr1.txt>
#import <engine/fsr1_easu_alpha.txt>

void main() {
 // Interpolated UV already maps the native target's pixel center into the low
 // cache. This also handles OpenFL's retained allocation and cropped UV rectangle.
 vec2 sourcePosition = openfl_TextureCoordv * openfl_TextureSize - 0.5;
 uvec4 unused = uvec4(0u);
 uvec4 con1 = floatBitsToUint(vec4(1.0,1.0,1.0,-1.0) / openfl_TextureSize.xyxy);
 uvec4 con2 = floatBitsToUint(vec4(-1.0,2.0,1.0,2.0) / openfl_TextureSize.xyxy);
 uvec4 con3 = floatBitsToUint(vec4(0.0,4.0,0.0,0.0) / openfl_TextureSize.xyxy);
 vec4 color;
 FsrEasuRGBA(color, sourcePosition, unused, con1, con2, con3);
 color.a = clamp(color.a, 0.0, 1.0);
 color.rgb = clamp(color.rgb, vec3(0.0), vec3(color.a));
 // Display/cache draws use OpenFL's transform flag, outside Flixel's geometry batch.
 if (color.a > 0.0 && openfl_HasColorTransform) {
  color.rgb /= color.a;
  color = clamp(openfl_ColorOffsetv + color * vec4(openfl_ColorMultiplierv.rgb, 1.0), 0.0, 1.0);
  color.rgb *= color.a;
 }
 gl_FragColor = color * openfl_Alphav;
}
