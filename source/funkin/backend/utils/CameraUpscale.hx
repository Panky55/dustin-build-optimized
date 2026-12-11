package funkin.backend.utils;

import flixel.FlxCamera;
import flixel.graphics.tile.FlxGraphicsShader;
import funkin.backend.shaders.CustomShader;
import openfl.display.BitmapData;
import openfl.display.GraphicsShader;
import openfl.display.Shader;
import openfl.display.Sprite;
import openfl.filters.BitmapFilter;
import openfl.filters.ShaderFilter;
import openfl.geom.Matrix;

private typedef CameraUpscaleState = {
 var camera:FlxCamera;
 var sprite:Sprite;
 var content:Sprite;
 var lowResolution:Sprite;
 var originalShader:Shader;
 var originalCache:Bool;
 var originalMatrix:Matrix;
 var easu:CustomShader;
 var rcas:CustomShader;
 var finalFilters:Array<BitmapFilter>;
 var scale:Float;
 var width:Float;
 var height:Float;
};

/** A low-resolution effects cache, a native-resolution EASU cache, then RCAS. */
@:keep
@:access(openfl.display.DisplayObject)
@:access(openfl.display.BitmapData)
@:access(openfl.filters.BitmapFilter)
class CameraUpscale {
 private static var states:Map<FlxCamera, CameraUpscaleState> = new Map();
 private static var initialized:Bool = false;
 private static var passthrough:GraphicsShader;

 public static function enable(camera:FlxCamera, scale:Float = 0.9, sharpness:Float = 0.2):Void {
  if (camera == null || camera.flashSprite == null || scale <= 0 || scale >= 1 || states.exists(camera)) return;
  if (!initialized) {
   initialized = true;
   FlxG.signals.postDraw.add(prepare);
   FlxG.signals.preStateSwitch.add(clear);
   FlxG.cameras.cameraRemoved.add(disable);
   passthrough = new GraphicsShader();
  }

  var sprite = camera.flashSprite;
  var content = new Sprite();
  var low = new Sprite();
  var easu = new CustomShader("engine/fsr1_easu", "330 compatibility");
  var rcas = new CustomShader("engine/fsr1_rcas", "330 compatibility");
  for (shader in [easu, rcas]) {
   shader.shaderPrefix = "#extension GL_ARB_gpu_shader5 : require\n#extension GL_ARB_shading_language_packing : require\n";
   shader.hset("activeSize", [1.0, 1.0]);
  }
  rcas.hset("sharpness", Math.max(0, Math.min(2, sharpness)));

  var state:CameraUpscaleState = {
   camera: camera, sprite: sprite, content: content, lowResolution: low,
   originalShader: sprite.shader, originalCache: sprite.__cacheAsBitmap,
   originalMatrix: sprite.cacheAsBitmapMatrix, easu: easu, rcas: rcas,
   finalFilters: [new ShaderFilter(rcas)], scale: scale, width: 0, height: 0
  };
  states.set(camera, state);

  // Keep flashSprite in the game display list: Flixel uses it to reorder/remove cameras.
  // A separate content root prevents EASU's display shader inheriting onto scene geometry.
  while (sprite.numChildren > 0) content.addChild(sprite.getChildAt(0));
  low.addChild(content);
  sprite.addChild(low);
  content.shader = state.originalShader == null ? passthrough : state.originalShader;
  low.shader = easu;
  low.cacheAsBitmap = true;
  sprite.shader = null;
  sprite.cacheAsBitmap = true;
  sprite.cacheAsBitmapMatrix = new Matrix();
  easu.onGLUpdate.add(function() { updateViewport(easu); });
  rcas.onGLUpdate.add(function() { updateViewport(rcas); });
  resize(state);
 }

 private static function updateViewport(shader:CustomShader):Void {
  var input:BitmapData = shader.data.bitmap.input;
  if (input == null) return;
  var rect = input.__uvRect;
  var value:Array<Float> = shader.data.activeSize.value;
  value[0] = rect != null ? rect.width : input.width;
  value[1] = rect != null ? rect.height : input.height;
 }

 private static function resize(state:CameraUpscaleState):Void {
  var camera = state.camera;
  var width = camera.width * camera.initialZoom * FlxG.scaleMode.scale.x;
  var height = camera.height * camera.initialZoom * FlxG.scaleMode.scale.y;
  if (state.width == width && state.height == height) return;
  state.width = width;
  state.height = height;
  // Flixel's content is centered at the camera origin. Positive cache bounds avoid
  // OpenFL's unscaled negative-cache-offset path and keep texel zero top-left aligned.
  state.lowResolution.x = -width * 0.5;
  state.lowResolution.y = -height * 0.5;
  state.content.x = width * 0.5;
  state.content.y = height * 0.5;
  var pixelRatio = FlxG.stage.window.scale;
  var sx = Math.max(1, Math.round(width * pixelRatio * state.scale)) / (width * pixelRatio);
  var sy = Math.max(1, Math.round(height * pixelRatio * state.scale)) / (height * pixelRatio);
  var matrix = new Matrix();
  matrix.scale(sx, sy);
  state.lowResolution.cacheAsBitmapMatrix = matrix;
  discardCache(state.lowResolution);
  discardCache(state.sprite);
 }

 private static function prepare():Void {
  for (state in states) {
   if (state.camera.flashSprite == null) continue;
   resize(state);
   var sprite = state.sprite;
   // Flixel updates this cloned list each frame; song draw hooks may remove identity
   // effects from it. Route that exact list before FSR, including newly added effects.
   var effects = sprite.__filters;
   if (effects != state.finalFilters) {
    state.lowResolution.__filters = effects;
    sprite.__filters = state.finalFilters;
   }
   if (effects != null) for (filter in effects) {
    if (filter is ShaderFilter) {
     var shader = cast(filter, ShaderFilter).shader;
     if (shader is FlxGraphicsShader) cast(shader, FlxGraphicsShader).setCamSize(0, 0,
      state.width * state.scale * FlxG.stage.window.scale,
      state.height * state.scale * FlxG.stage.window.scale);
    }
   }
   // Keep both caches live even when the only changing input is a shader uniform.
   state.lowResolution.__setRenderDirty();
   sprite.__setRenderDirty();
  }
 }

 private static function discardCache(sprite:Sprite):Void {
  var buffers = [sprite.__cacheBitmapData, sprite.__cacheBitmapData2, sprite.__cacheBitmapData3];
  for (i in 0...buffers.length) {
   var bitmap = buffers[i];
   if (bitmap != null && buffers.indexOf(bitmap) == i) bitmap.dispose();
  }
  sprite.__cacheBitmap = null;
  sprite.__cacheBitmapData = null;
  sprite.__cacheBitmapData2 = null;
  sprite.__cacheBitmapData3 = null;
  sprite.__cacheBitmapRenderer = null;
  sprite.__cacheBitmapColorTransform = null;
 }

 public static function disable(camera:FlxCamera):Void {
  var state = states.get(camera);
  if (state == null) return;
  states.remove(camera);
  var sprite = state.sprite;
  sprite.removeChild(state.lowResolution);
  while (state.content.numChildren > 0) sprite.addChild(state.content.getChildAt(0));
  sprite.shader = state.originalShader;
  sprite.cacheAsBitmapMatrix = state.originalMatrix;
  sprite.cacheAsBitmap = state.originalCache;
  @:privateAccess sprite.filters = camera.filtersEnabled ? camera._filters : null;
  discardCache(state.lowResolution);
  discardCache(sprite);
 }

 public static function disableAll(cameras:Array<FlxCamera>):Void {
  if (cameras != null) for (camera in cameras) disable(camera);
 }

 private static function clear():Void {
  for (camera in [for (camera in states.keys()) camera]) disable(camera);
 }
}
