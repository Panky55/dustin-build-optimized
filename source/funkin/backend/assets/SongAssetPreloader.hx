package funkin.backend.assets;

import funkin.backend.chart.ChartData;

#if (ALLOW_MULTITHREADING && MOD_SUPPORT && sys)
import funkin.backend.system.Main;
import funkin.backend.system.Flags;
import funkin.options.Options;
import haxe.io.Path;
import lime.graphics.Image;
import lime.media.AudioBuffer;
import openfl.utils.Assets;
import sys.FileSystem;
import sys.thread.Lock;
import sys.thread.Thread;

private typedef SongDecodeJob = {
 var path:String;
 var image:Bool;
 var modified:Float;
 var size:Int;
 var started:Bool;
 var complete:Lock;
 var result:Dynamic;
};
#end

/** Decodes local song assets ahead of use; shared caches and GPU work stay on the main thread. */
@:keep
class SongAssetPreloader {
 public static var enabled:Bool = true;

 #if (ALLOW_MULTITHREADING && MOD_SUPPORT && sys)
 private static var jobs:Map<String, SongDecodeJob> = [];
 private static var pending:Array<SongDecodeJob> = [];
 private static var next:Int = 0;
 private static var inFlight:Int = 0;
 private static var active:Bool = false;
 private static var owner:Thread;
 private static inline var MAX_IN_FLIGHT:Int = 4;
 private static inline var VINDICATION_MAX_IN_FLIGHT:Int = 2;
 private static var inFlightLimit:Int = MAX_IN_FLIGHT;

 public static function begin(song:ChartData, difficulty:String):Void {
  finish();
  if (!enabled || song == null || Main.gameThreads.length == 0) return;
  inFlightLimit = song.meta != null && song.meta.name != null && song.meta.name.toLowerCase() == "vindication"
   ? VINDICATION_MAX_IN_FLIGHT : MAX_IN_FLIGHT;
  owner = Thread.current();
  active = true;

  // Overlap long audio decodes with stage construction. Preserve streaming options.
  if (!Options.streamedMusic)
   add(Paths.inst(song.meta.name, difficulty, song.meta.instSuffix), false);
  if (!Options.streamedVocals || !Options.streamedMusic) {
   if (song.meta.needsVoices) add(Paths.voices(song.meta.name, difficulty, song.meta.vocalsSuffix), false);
   for (line in song.strumLines) if (line != null && line.vocalsSuffix != null && line.vocalsSuffix != "")
    add(Paths.voices(song.meta.name, difficulty, line.vocalsSuffix), false);
  }

  var stageName = song.stage == null || song.stage == "" ? Flags.DEFAULT_STAGE : song.stage;
  var stage = readXML(Paths.xml('stages/$stageName'));
  if (stage != null) {
   var folder = stage.get("folder");
   if (folder == null) folder = "";
   if (folder != "" && !StringTools.endsWith(folder, "/")) folder += "/";
   addStageImages(stage, folder);
  }
  for (line in song.strumLines) if (line != null && line.characters != null) for (name in line.characters) {
   var xml = readXML(Paths.xml('characters/$name'));
   if (xml != null) addGraphic('characters/${xml.exists("sprite") ? xml.get("sprite") : name}');
  }
  startMore();
 }

 private static function readXML(id:String):Xml {
  try {
   if (Assets.exists(id)) return Xml.parse(Assets.getText(id)).firstElement();
  } catch (_:Dynamic) {}
  return null;
 }

 private static function addStageImages(xml:Xml, folder:String):Void {
  for (node in xml.elements()) switch (node.nodeName) {
   case "sprite", "spr", "sparrow":
    if (node.exists("sprite") && node.exists("name")) addGraphic(folder + node.get("sprite"));
   case "high-memory":
    if (!Options.lowMemoryMode) addStageImages(node, folder);
   case "low-memory":
    if (Options.lowMemoryMode) addStageImages(node, folder);
   default:
  }
 }

 private static function addGraphic(name:String):Void {
  var path = Paths.image(name, null, true);
  var base = Path.withoutExtension(path);
  // Animate atlases construct their own resources; keep their existing loader.
  if (Assets.exists('$base/Animation.json')) return;
  if (Assets.exists('$base/1.${Flags.IMAGE_EXT}')) {
   var index = 1;
   while (Assets.exists('$base/$index.${Flags.IMAGE_EXT}')) add('$base/${index++}.${Flags.IMAGE_EXT}', true);
  } else add(path, true);
 }

 private static function add(id:String, image:Bool):Void {
  if (!Assets.exists(id) || (image ? Assets.cache.hasBitmapData(id) : Assets.cache.hasSound(id))) return;
  // Resolve libraries and paths on the main thread. Non-file resources retain
  // their existing loaders, including embedded assets and zip libraries.
  var path = Assets.getPath(id);
  if (path == null || !FileSystem.exists(path) || FileSystem.isDirectory(path)) return;
  path = FileSystem.fullPath(path);
  if (jobs.exists(path)) return;
  var stat = FileSystem.stat(path);
  var job:SongDecodeJob = {
   path: path, image: image, modified: stat.mtime.getTime(), size: stat.size,
   started: false, complete: new Lock(), result: null
  };
  jobs.set(path, job);
  pending.push(job);
 }

 private static function startMore():Void {
  // Completed but unconsumed results occupy slots, bounding temporary memory.
  while (inFlight < inFlightLimit && next < pending.length) {
   var job = pending[next++];
   if (!jobs.exists(job.path)) continue;
   job.started = true;
   inFlight++;
   Main.execAsync(function() {
    try {
     job.result = job.image ? cast Image.fromFile(job.path) : cast AudioBuffer.fromFile(job.path);
    } catch (_:Dynamic) {
     // Failed speculation falls back to the normal loader.
    }
    job.complete.release();
   });
  }
 }

 private static function take(path:String, image:Bool):Dynamic {
  if (!active || Thread.current() != owner) return null;
  var key = FileSystem.fullPath(path);
  var job = jobs.get(key);
  if (job == null || job.image != image) return null;
  jobs.remove(key);
  var result:Dynamic = null;
  if (job.started) {
   job.complete.wait();
   inFlight--;
   result = job.result;
   job.result = null;
   try {
    var stat = FileSystem.stat(path);
    if (stat.mtime.getTime() != job.modified || stat.size != job.size) result = null;
   } catch (_:Dynamic) { result = null; }
  }
  startMore();
  return result;
 }

 public static function takeImage(path:String):Image return take(path, true);
 public static function takeAudio(path:String):AudioBuffer return take(path, false);

 public static function finish():Void {
  active = false;
  for (job in jobs) if (job.started) {
   job.complete.wait();
   job.result = null;
  }
  jobs.clear();
  pending = [];
  next = inFlight = 0;
  inFlightLimit = MAX_IN_FLIGHT;
 }
 #else
 public static function begin(song:ChartData, difficulty:String):Void {}
 public static function finish():Void {}
 #end
}
