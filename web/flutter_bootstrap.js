{{flutter_js}}
{{flutter_build_config}}
// Keep the same phone-sized Flutter view on a Windows desktop.
_flutter.loader.load({config:{hostElement:document.getElementById('phone'),canvasKitBaseUrl:'canvaskit/',fontFallbackBaseUrl:'fonts/fallback/'},onEntrypointLoaded:async function(initializer){
 const engine=await initializer.initializeEngine({hostElement:document.getElementById('phone'),canvasKitBaseUrl:'canvaskit/',fontFallbackBaseUrl:'fonts/fallback/'});
 await engine.runApp();document.getElementById('loading')?.remove();
}});
