import AppKit
import WebKit

// Metal encodes and waits on a serial worker so WebKit can keep handling drags.
final class LiveBridge: NSObject, WKScriptMessageHandlerWithReply {
  private let queue = DispatchQueue(label: "local.cauliflower.guides", qos: .userInitiated)
  func userContentController(
    _ controller: WKUserContentController,
    didReceive message: WKScriptMessage,
    replyHandler: @escaping (Any?, String?) -> Void
  ) {
    guard message.frameInfo.isMainFrame,
      message.frameInfo.request.url?.isFileURL == true,
      let numbers = message.body as? [NSNumber], [6, 10].contains(numbers.count),
      let first = UInt32(exactly: numbers[0].doubleValue),
      let last = UInt32(exactly: numbers[numbers.count == 10 ? 8 : 5].doubleValue)
    else {
      replyHandler(nil, "Invalid render request")
      return
    }
    let params = numbers.map { $0.floatValue }
    let levels = UInt32(exactly: numbers[4].doubleValue) ?? 0
    queue.async {
      let image = autoreleasepool {
        if params.count == 10 {
          return renderSurface(
            first, params[1], params[2], params[3], params[4], params[5], params[6], params[7],
            last, params[9]
          )
        }
        return renderGuides(params[0], params[1], params[2], params[3], levels, last)
      }
      DispatchQueue.main.async {
        if image.contains("data:image/png;") {
          replyHandler(image, nil)
        } else {
          replyHandler(nil, image)
        }
      }
    }
  }
}

// All images live in one offline document. The app never needs the HIP,
// project checkout, Python environment or original render directories.
final class Inspector: NSObject, NSApplicationDelegate, WKNavigationDelegate {
  var window: NSWindow!
  let checking = CommandLine.arguments.contains("--check")

  func applicationDidFinishLaunching(_ notification: Notification) {
    let menu = NSMenu()
    let appMenu = NSMenu()
    let item = NSMenuItem()
    menu.addItem(item)
    item.submenu = appMenu
    appMenu.addItem(
      withTitle: "Quit Cloud Studies", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    NSApp.mainMenu = menu
    let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1200, height: 800)
    let size = NSSize(width: min(1420, screen.width * 0.94), height: min(900, screen.height * 0.88))
    window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.titled, .closable, .resizable, .miniaturizable],
      backing: .buffered, defer: false)
    window.title = "Cloud Studies"
    window.minSize = NSSize(width: 840, height: 600)
    window.center()
    let config = WKWebViewConfiguration()
    config.userContentController.addScriptMessageHandler(
      LiveBridge(), contentWorld: .page, name: "guides")
    let view = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
    window.contentView = view
    view.navigationDelegate = self
    guard let page = Bundle.main.url(forResource: "Cloud Studies", withExtension: "html") else {
      fatalError("Missing comparison page")
    }
    view.loadFileURL(page, allowingReadAccessTo: page)
    if checking {
      DispatchQueue.main.asyncAfter(deadline: .now() + 90) { exit(2) }
    } else {
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

  func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
    guard checking else { return }
    // Exercise the packaged document in the same WebKit runtime as the UI.
    Task { @MainActor in
      do {
        let number = try await view.callAsyncJavaScript(
          """
          if(study){
            if(group!=='trial'||Object.keys(study.frames).length!==549)throw Error('Missing physics frames');
            for(const view of ['side','top','front']){
              await setCamera(view);
              for(const t of [60,0,31,15]){
                await seekTrial(t);
                for(const m of panels){
                  if($('run'+m).src!==study.frames[m+view+t])throw Error('Out of sync');
                  await $('run'+m).decode();
                }
              }
            }
            await seekTrial(60);
            playTrial();
            if(+(document.getElementById('seconds').value)!==0)throw Error('Physics restart failed');
            await seekTrial(20);
            if(trialTimer!==null)throw Error('Seek did not pause');
            setGroup('growth');
          }
          async function generationResult(){
            while(treeBusy)await new Promise(resolve=>setTimeout(resolve,30));
            if(displayed!==desired)throw Error($('stats').textContent);
            await $('b').decode();
            return treeImage;
          }
          if(group!=='growth')throw Error('Missing growth tab');
          for(const option of $('left').options){
            $('left').value=option.value;
            $('left').onchange();
            await $('a').decode();
            if($('a').src!==imgs[option.value])throw Error('Photo mismatch');
          }
          const full=await generationResult();
          setGeneration(0);
          const frames=[await generationResult()];
          for(let i=1;i<=6;i++){
            $('steps').children[i].click();
            frames.push(await generationResult());
            if(frames[i]===frames[i-1])throw Error('No growth at '+i);
          }
          step(-1);
          if(await generationResult()!==frames[5])throw Error('Steps are not reproducible');
          if(frames[5]!==full)throw Error('Default generation changed');
          async function scrub(t) {
            clockInput.value=t;
            clockInput.dispatchEvent(new Event('input'));
            return await generationResult();
          }
          if(await scrub(0)!==frames[0])throw Error('Start is not the bare sphere');
          const middle=await scrub(500);
          if(middle===full||middle===frames[0])throw Error('Time did not change pose');
          await scrub(750);
          if(await scrub(500)!==middle)throw Error('Scrub did not reproduce the same frame');
          if(await scrub(1000)!==full)throw Error('End pose changed');
          $('growPlay').click();
          if(!playing||+clockInput.value!==0)throw Error('Playback did not restart');
          advanceGrowth(lastTick+100);
          if(+clockInput.value===0)throw Error('Playback did not advance');
          if(await scrub(1000)!==full||playing)throw Error('Scrubbing did not pause');
          setGeneration(3);
          await generationResult();
          for(const p of params){
            p.value=p.min;
            p.dispatchEvent(new Event('input'));
            if(await generationResult()===frames[3])throw Error('Inactive '+p.id);
            p.value=p.defaultValue;
          }
          $('restore').click();
          if(await generationResult()!==frames[0])throw Error('Reset failed');
          setGroup('live');
          async function result(){
            while(running)await new Promise(resolve=>setTimeout(resolve,40));
            if(completed!==revision)throw Error($('status').textContent);
            await $('b').decode();
            return currentFrame;
          }
          if(group!=='live'||$('a').src!==imgs.photo)throw Error('Missing photo');
          const first=await result();
          const canvas=document.createElement('canvas');
          canvas.width=960;canvas.height=540;
          const ctx=canvas.getContext('2d');
          async function pixels(url){
            const im=new Image();im.src=url;await im.decode();
            ctx.drawImage(im,0,0);
            return ctx.getImageData(0,0,960,540).data;
          }
          const saved=await pixels(imgs['bank/guides']), actual=await pixels(first);
          if(saved.some((v,i)=>Math.abs(v-actual[i])>1))throw Error('Guides mismatch');
          for(const [i,value] of [[1,2.3],[2,.65],[3,.9],[4,3],[5,1],[0,0],[0,1],[0,2],[0,4]]){
            const before=currentFrame;
            controls[i].value=value;
            controls[i].dispatchEvent(new Event('input'));
            if(await result()===before)throw Error('Control had no effect '+i);
          }
          for(let i=1;i<15;i++){controls[1].value=i/5+1;edit()}
          $('defaults').click();
          if(await result()!==first)throw Error('Reset failed');
          for (const [group, n] of [['bank',11],['cloud',10],['sphere',10],['motion',2]]) {
              setGroup(group);
              if (keys.length !== n) throw Error(group);
              step(1);
              $('wipe').click();
              $('zoom').value=2;
              transform();
              for(const el of [$('a'),$('b')]) await el.decode();
          }
          for(const url of Object.values(imgs)) {
              const im=new Image();
              im.src=url;
              await im.decode();
          }
          return Object.keys(imgs).length;
          """, arguments: [:], in: nil, contentWorld: .page)
        print("Decoded images", number ?? "nil")
        exit([154, 156].contains(number as? Int ?? 0) ? 0 : 1)
      } catch {
        print(error)
        exit(1)
      }
    }
  }
}

let app = NSApplication.shared
let inspector = Inspector()
app.delegate = inspector
app.setActivationPolicy(inspector.checking ? .accessory : .regular)
app.run()
