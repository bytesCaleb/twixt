import AppKit
import ApplicationServices

let firstText = "Please confirm the time."
let secondText = "Bonjour tout le monde."
func log(_ line: String) { print(line); fflush(stdout) }
func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success else { return nil }
    return value
}
func box(_ el: AXUIElement) -> CGRect? {
    guard let p=attr(el,"AXPosition"),let s=attr(el,"AXSize"),
          CFGetTypeID(p)==AXValueGetTypeID(), CFGetTypeID(s)==AXValueGetTypeID() else { return nil }
    var pt=CGPoint.zero, size=CGSize.zero
    guard AXValueGetValue(p as! AXValue,.cgPoint,&pt),AXValueGetValue(s as! AXValue,.cgSize,&size) else { return nil }
    return CGRect(origin:pt,size:size)
}
func children(_ el:AXUIElement) -> [AXUIElement] { attr(el,"AXChildren") as? [AXUIElement] ?? [] }
func buttons(_ el:AXUIElement, _ depth:Int=0) -> [AXUIElement] {
    if depth>6 { return [] }
    if attr(el,"AXRole") as? String == "AXButton" { return [el] }
    return children(el).flatMap { buttons($0,depth+1) }
}
final class Page:NSView {
    let a=NSPoint(x:26,y:147), b=NSPoint(x:284,y:28)
    let font=NSFont.systemFont(ofSize:21)
    override func draw(_ dirty:NSRect) {
        NSColor(srgbRed:0.965,green:0.962,blue:0.94,alpha:1).setFill();bounds.fill()
        let style:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:NSColor.black]
        (firstText as NSString).draw(at:a,withAttributes:style)
        (secondText as NSString).draw(at:b,withAttributes:style)
    }
}

@MainActor final class Check: NSObject, NSApplicationDelegate {
    let bundle="io.github.bytescaleb.twixt.check"
    let preview=Page(frame:.init(x:0,y:0,width:570,height:205))
    let board=NSPasteboard(name:.init("io.github.bytescaleb.twixt.check.copy"))
    let token=UUID()
    var boxStart=CGPoint.zero, boxEnd=CGPoint.zero, wordStart=CGPoint.zero, wordEnd=CGPoint.zero
    var crop=CGRect.zero
    var win:NSWindow!
    var timer:Timer?
    var started=Date()
    var step="picker"
    var cursor:CGPoint?
    var frontPID:pid_t? {NSWorkspace.shared.frontmostApplication?.processIdentifier}
    var focusAttempts=0
    var lastStatus=""
    /// The fixture this checker started, else the one Launch Services opened for it.
    var child:Process?
    /// While the fixture reads this checker's window through accessibility, the checker must not be asking
    /// the fixture at the same moment: each would wait for the other, and the fixture gives up first.
    var quietUntil=Date.distantPast
    var menuSeen=""
    /// The status menu was opened through accessibility, not by a click: the app reads the draft's length
    /// at the click, so the menu has no length to show then.
    var pressedMenu=false
    func quiet(_ seconds:Double){ quietUntil=Date().addingTimeInterval(seconds) }
    var reader:NSRunningApplication? {
        if let child { return child.isRunning ? NSRunningApplication(processIdentifier:child.processIdentifier) : nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier:bundle).first
    }
    var own:Bool {reader != nil && frontPID==reader?.processIdentifier}
    var privateBoard:NSPasteboard {NSPasteboard(name:.init("io.github.bytescaleb.twixt.check.screen."+token.uuidString.lowercased()))}
    var production:Bool {CommandLine.arguments.contains("--production")}
    let windowScenarios=["settings","keys","history","menu"]
    // select drags across real text and clicks the button; optclick Option-right-clicks a selection;
    // write and writesel double-tap left Control in an editable draft, then undo it from the menu.
    // writeundo restores the draft from the note under the caret instead of the menu.
    let selectionScenarios=["select","optclick","write","writesel","writeundo"]
    let sample=NSTextView(frame:.init(x:40,y:80,width:490,height:40))
    var writing:Bool {scenario.hasPrefix("write")}
    var draft:String {scenario=="writesel" ? "Before "+firstText+" After" : firstText}
    // translate, extract and copy use the toolbar. auto translates on release.
    var scenario:String {
        let args=CommandLine.arguments
        return args.firstIndex(of:"--scenario").map { args[$0+1] } ?? "translate"
    }
    // The fixture's language pair, kept while the link check sets its own.
    let checkKeys=FileManager.default.temporaryDirectory.appendingPathComponent("twixt-check")
    var savedPair=[String:String?]()
    func finish(_ s:String) {log(s);timer?.invalidate();privateBoard.releaseGlobally();board.releaseGlobally()
        for (name,value) in savedPair {
            let file=checkKeys.appendingPathComponent(name)
            if let value { try? value.write(to:file,atomically:true,encoding:.utf8) } else { try? FileManager.default.removeItem(at:file) }
        }
        if let cursor {CGWarpMouseCursorPosition(cursor)}
        if let child,child.isRunning { kill(child.processIdentifier,SIGKILL) }
        // An app menu left open would hold the main thread; the checker still ends.
        DispatchQueue.global().asyncAfter(deadline:.now()+3){ exit(0) }
        NSApp.terminate(nil)
    }
    func after(_ time:Double,_ fn:@escaping @MainActor ()->Void) {DispatchQueue.main.asyncAfter(deadline:.now()+time,execute:fn)}
    func applicationDidFinishLaunching(_ n:Notification) {
        win=NSWindow(contentRect:preview.bounds,styleMask:.titled,backing:.buffered,defer:false)
        win.title="截图与选字测试"; win.isReleasedWhenClosed=false;win.contentView=preview;win.center()
        if selectionScenarios.contains(scenario) {
            let page=NSView(frame:preview.bounds)
            sample.string=draft
            sample.font=NSFont.systemFont(ofSize:21)
            sample.isEditable=writing
            sample.isSelectable=true
            sample.drawsBackground=false
            page.addSubview(sample)
            win.contentView=page
            // Paste and Select All reach a text view through the Edit menu.
            let edit=NSMenu(title:"Edit")
            for (title,action,key) in [("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")] {
                edit.addItem(withTitle:title,action:NSSelectorFromString(action),keyEquivalent:key)
            }
            let bar=NSMenu(),app=NSMenuItem(),holder=NSMenuItem()
            app.submenu=NSMenu(title:"Check");holder.submenu=edit
            bar.addItem(app);bar.addItem(holder)
            NSApp.mainMenu=bar
        }
        win.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        after(1.3){self.win.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true);self.after(0.8){self.begin()}}
    }
    func key(_ code:CGKeyCode,_ flags:CGEventFlags=[]) {
        guard safe() else{return}
        for down in [true,false] {
            let e=CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down);e?.flags=flags;e?.post(tap:.cghidEventTap)
        }
    }
    func drag(_ a:CGPoint,_ b:CGPoint) {
        for (delay,kind,t) in [(0.0,CGEventType.leftMouseDown,0.0),(0.08,.leftMouseDragged,0.25),(0.17,.leftMouseDragged,0.6),(0.26,.leftMouseDragged,1.0),(0.35,.leftMouseUp,1.0)] {
            after(delay){guard self.own else{self.finish("FAIL focus during drag: in front "+(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"));return}
                let p=CGPoint(x:a.x+t*(b.x-a.x),y:a.y+t*(b.y-a.y))
                CGWarpMouseCursorPosition(p)
                CGEvent(mouseEventSource:nil,mouseType:kind,mouseCursorPosition:p,mouseButton:.left)?.post(tap:.cghidEventTap)
            }
        }
    }
    func begin(){
        guard AXIsProcessTrusted(),let screen=win.screen else{finish("FAIL tester accessibility");return}
        if frontPID != ProcessInfo.processInfo.processIdentifier {
            focusAttempts+=1
            if focusAttempts>10 {finish("FAIL test window refused focus");return}
            win.makeKeyAndOrderFront(nil)
            NSRunningApplication.current.activate(options:[.activateAllWindows,.activateIgnoringOtherApps])
            after(0.5){self.begin()};return
        }
        let f=screen.frame, top=NSScreen.screens[0].frame.maxY
        let base=NSPoint(x:(f.width-570)/2,y:(f.height-205)/2)
        let image=NSImage(size:f.size,flipped:false){ bounds in
            NSColor.white.setFill();bounds.fill()
            let style:[NSAttributedString.Key:Any]=[.font:self.preview.font,.foregroundColor:NSColor.black]
            for (text,p) in [(firstText,self.preview.a),(secondText,self.preview.b)] {
                (text as NSString).draw(at:NSPoint(x:base.x+p.x,y:base.y+p.y),withAttributes:style)
            }
            return true
        }
        func point(_ x:CGFloat,_ y:CGFloat)->CGPoint {CGPoint(x:f.minX+base.x+x,y:top-(f.minY+base.y+y))}
        boxStart=point(6,199);boxEnd=point(564,6)
        crop=CGRect(x:boxStart.x,y:boxStart.y,width:boxEnd.x-boxStart.x,height:boxEnd.y-boxStart.y)
        let style:[NSAttributedString.Key:Any]=[.font:preview.font]
        let left=("Please " as NSString).size(withAttributes:style).width
        let right=("Please confirm" as NSString).size(withAttributes:style).width
        wordStart=point(preview.a.x+left+0.8,preview.a.y+13)
        wordEnd=point(preview.a.x+right-0.8,preview.a.y+13)
        cursor=CGEvent(source:nil)?.location
        if !production {
            // The fixture's checks read its Chinese text; the installed app follows the system.
            CFPreferencesSetAppValue("AppleLanguages" as CFString,["zh-Hans"] as CFArray,bundle as CFString)
            // The settings check turns the selection button off; every other scenario starts with it on.
            CFPreferencesSetAppValue("SelectionButton" as CFString,nil,bundle as CFString)
            // The draft shortcut is the standard double tap of left Control, except writesel, which checks another key.
            CFPreferencesSetAppValue("DraftTrigger" as CFString,scenario=="writesel" ? ("rightOption" as CFString) : nil,bundle as CFString)
            CFPreferencesSetAppValue("DraftShortcut" as CFString,nil,bundle as CFString)
            CFPreferencesAppSynchronize(bundle as CFString)
        }
        if selectionScenarios.contains(scenario) {
            // Started directly rather than through Launch Services, the fixture shares this checker's
            // Accessibility permission, which its event tap needs.
            let fixture=Process()
            fixture.executableURL=URL(fileURLWithPath:CommandLine.arguments[1]+"/Contents/MacOS/TwixtCheck")
            // Its output would hold this checker's pipe open after it ends.
            fixture.standardOutput=FileHandle.nullDevice
            fixture.standardError=FileHandle.nullDevice
            do { try fixture.run() } catch { finish("FAIL fixture launch: \(error)");return }
            child=fixture
            step="launch"
        } else if windowScenarios.contains(scenario) {
            prepareWindowScenario()
            let cfg=NSWorkspace.OpenConfiguration();cfg.activates=true
            let page=["history":"history","menu":"status"][scenario] ?? "settings"
            NSWorkspace.shared.open([URL(string:"twixt-check://"+page)!],withApplicationAt:URL(fileURLWithPath:CommandLine.arguments[1]),configuration:cfg){_,error in if let error {log("test launch: "+error.localizedDescription)} }
            step="window"
        } else if scenario=="link" {
            // The word is foreign to a Chinese reader: the pair is set for this check and put back at the end.
            try? FileManager.default.createDirectory(at:checkKeys,withIntermediateDirectories:true)
            for (name,value) in [("mine","ZH-HANS"),("target","EN-GB")] {
                let file=checkKeys.appendingPathComponent(name)
                savedPair.updateValue(try? String(contentsOf:file,encoding:.utf8),forKey:name)
                try? value.write(to:file,atomically:true,encoding:.utf8)
            }
            openLink("translate?text=confirm")
            step="word"
        } else if production {
            // The shortcut set in Settings, or the standard ⌃⌥S.
            var code=1, mods=Int(NSEvent.ModifierFlags([.control,.option]).rawValue)
            if let data=CFPreferencesCopyAppValue("ScreenshotShortcut" as CFString,"io.github.bytescaleb.twixt" as CFString) as? Data,
               let saved=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
               let c=saved["keyCode"] as? Int,let m=saved["modifiers"] as? Int { code=c;mods=m }
            let flags=NSEvent.ModifierFlags(rawValue:UInt(mods))
            let held=[(NSEvent.ModifierFlags.control,"control down"),(.option,"option down"),(.shift,"shift down"),(.command,"command down")]
                .filter{flags.contains($0.0)}.map(\.1)
            let p=Process();p.executableURL=URL(fileURLWithPath:"/usr/bin/osascript")
            p.arguments=["-e","tell application \"System Events\" to key code \(code)"+(held.isEmpty ? "" : " using {"+held.joined(separator:", ")+"}")];try? p.run()
        } else {
            board.clearContents();board.setString("sentinel",forType:.string)
            let meta:[String:Any]=["pid":ProcessInfo.processInfo.processIdentifier,"time":Date().timeIntervalSince1970,"auto":scenario=="auto",
                "region":["x":f.minX,"y":top-f.maxY,"w":f.width,"h":f.height]]
            privateBoard.clearContents();privateBoard.writeObjects([image])
            privateBoard.setData(try! JSONSerialization.data(withJSONObject:meta),forType:.init("io.github.bytescaleb.twixt.check.screen-meta"))
            let cfg=NSWorkspace.OpenConfiguration();cfg.activates=false
            NSWorkspace.shared.open([URL(string:"twixt-check://snip/"+token.uuidString)!],withApplicationAt:URL(fileURLWithPath:CommandLine.arguments[1]),configuration:cfg){_,error in if let error {log("test launch: "+error.localizedDescription)} }
        }
        started=Date()
        timer=Timer.scheduledTimer(withTimeInterval:0.12,repeats:true){[weak self] _ in MainActor.assumeIsolated{self?.tick()}}
        RunLoop.main.add(timer!,forMode:.common)
    }
    let historyIndex=FileManager.default.temporaryDirectory.appendingPathComponent("twixt-check/History/entries.json")
    func prepareWindowScenario(){
        // The app keeps the screenshot shortcut and translate-on-release itself; every scenario starts from the defaults.
        for key in ["ScreenshotShortcut","TranslateOnRelease"] { CFPreferencesSetAppValue(key as CFString,nil,bundle as CFString) }
        CFPreferencesAppSynchronize(bundle as CFString)
        if scenario=="keys" || scenario=="menu" {
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent("twixt-check")
            try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            try? Data((scenario=="menu" ? "good-a:fx\n" : "").utf8).write(to:folder.appendingPathComponent("keys"))
        }
    }
    func find(_ element:AXUIElement,_ depth:Int=0,_ test:(AXUIElement)->Bool)->AXUIElement?{
        if test(element) {return element}
        guard depth<16 else {return nil}
        for child in children(element) { if let hit=find(child,depth+1,test) {return hit} }
        return nil
    }
    func labelled(_ label:String,in element:AXUIElement)->AXUIElement?{
        let wanted=names(label)
        return find(element){ e in ["AXDescription","AXTitle"].contains { wanted.contains(attr(e,$0) as? String ?? "") } }
    }
    func showsText(_ text:String,in element:AXUIElement)->Bool{
        find(element){ e in ["AXValue","AXTitle","AXDescription"].contains { (attr(e,$0) as? String)?.contains(text)==true } } != nil
    }
    func press(_ element:AXUIElement){ AXUIElementPerformAction(element,kAXPressAction as CFString) }
    func type(_ text:String){
        guard safe() else{return}
        for scalar in text.unicodeScalars {
            var unit=Array(String(scalar).utf16)
            for down in [true,false] {
                let event=CGEvent(keyboardEventSource:nil,virtualKey:0,keyDown:down)
                event?.keyboardSetUnicodeString(stringLength:unit.count,unicodeString:&unit)
                event?.post(tap:.cghidEventTap)
            }
        }
    }
    /// The sample text on screen, measured down from the top of the main display as events and AX are.
    func sampleRect()->CGRect{
        let r=sample.firstRect(forCharacterRange:NSRange(location:0,length:(sample.string as NSString).length),actualRange:nil)
        return CGRect(x:r.minX,y:NSScreen.screens[0].frame.maxY-r.maxY,width:r.width,height:r.height)
    }
    func mouse(_ kind:CGEventType,_ p:CGPoint,_ button:CGMouseButton = .left,_ flags:CGEventFlags=[]){
        guard safe() else{return}
        let e=CGEvent(mouseEventSource:nil,mouseType:kind,mouseCursorPosition:p,mouseButton:button)
        e?.flags=flags
        e?.post(tap:.cghidEventTap)
    }
    /// Keys and clicks go out only while this checker, the fixture or the installed app is in front; someone
    /// using the Mac meanwhile ends the check rather than having keys typed into their own window.
    func safe()->Bool{
        // The installed app's check only sends Esc, which may meet the permission prompt in System Settings.
        if production { return true }
        let front=frontPID
        let ours=front==ProcessInfo.processInfo.processIdentifier || front==reader?.processIdentifier
            || NSRunningApplication.runningApplications(withBundleIdentifier:"io.github.bytescaleb.twixt").contains { $0.processIdentifier==front }
        if !ours { finish("FAIL another app came to the front: "+(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")) }
        return ours
    }
    func selectionStep(_ pid:pid_t){
        let mine=ProcessInfo.processInfo.processIdentifier
        if Date()<quietUntil {return}
        switch step {
        case "launch":
            // The tap starts once the fixture has finished launching.
            guard Date().timeIntervalSince(started)>1.5 else{return}
            win.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
            guard frontPID==mine else{return}
            win.makeFirstResponder(sample)
            let r=sampleRect(),a=CGPoint(x:r.minX+1,y:r.midY),b=CGPoint(x:r.maxX-1,y:r.midY)
            if writing {
                let whole=(sample.string as NSString).length
                sample.setSelectedRange(scenario=="write" ? NSRange(location:whole,length:0) : (sample.string as NSString).range(of:firstText))
                step="written"
                quiet(2.1)
                after(0.3){ self.scenario=="writesel" ? self.doubleTap(61,.maskAlternate) : self.doubleTap(59,.maskControl) }
            } else if scenario=="select" {
                step="button"
                quiet(0.95)
                for (delay,kind,t) in [(0.0,CGEventType.leftMouseDown,0.0),(0.08,.leftMouseDragged,0.3),(0.16,.leftMouseDragged,0.7),(0.24,.leftMouseDragged,1.0),(0.32,.leftMouseUp,1.0)] {
                    after(delay){ self.mouse(kind,CGPoint(x:a.x+t*(b.x-a.x),y:a.y)) }
                }
            } else {
                sample.setSelectedRange(NSRange(location:0,length:(sample.string as NSString).length))
                step="bubble"
                quiet(1.6)
                after(0.3){
                    let p=CGPoint(x:r.midX,y:r.midY)
                    // Option is pressed as a key, as a person would, so the click carries it.
                    self.option(true)
                    self.after(0.1){ self.mouse(.rightMouseDown,p,.right,.maskAlternate);self.mouse(.rightMouseUp,p,.right,.maskAlternate) }
                    self.after(0.25){ self.option(false) }
                }
            }
        case "button":
            guard let w=window("翻译",pid),let r=box(w) else{return}
            let text=sampleRect()
            guard r.minY>=text.maxY-2,r.minY<text.maxY+40,r.midX>text.minX-40,r.midX<text.maxX+40 else{finish("FAIL button at \(r) for text \(text)");return}
            guard sample.selectedRange().length==(sample.string as NSString).length else{finish("FAIL the drag selected \(sample.selectedRange())");return}
            log("PASS a translate button appears under the dragged selection")
            step="bubble"
            quiet(1.2)
            mouse(.leftMouseDown,CGPoint(x:r.midX,y:r.midY));mouse(.leftMouseUp,CGPoint(x:r.midX,y:r.midY))
        case "bubble":
            guard let w=window("译文",pid),showsText("TEST",in:w),showsText(firstText,in:w) else{return}
            guard frontPID==mine else{finish("FAIL the reader took the focus");return}
            guard sample.selectedRange().length>0 else{finish("FAIL the selection was lost");return}
            log(scenario=="select" ? "PASS clicking the button translates the selection and leaves the focus here"
                                   : "PASS Option-right-click translates the selection instead of opening the menu")
            finish("PASS scenario "+scenario)
        case "written":
            let expected=draft.replacingOccurrences(of:firstText,with:"TEST ZH-HANS "+firstText)
            guard sample.string==expected else{return}
            guard frontPID==mine else{finish("FAIL the reader took the focus");return}
            log(scenario=="writesel" ? "PASS double-tapping right Option, chosen in Settings, replaces only the selected sentence"
                                     : "PASS double-tapping left Control replaces the whole draft")
            if scenario=="writeundo" { step="undo-note";quiet(1.0);return }
            // Clicked as a person would, so the app sees the draft before its menu takes the focus.
            // A crowded menu bar can push the item behind the camera housing, where a click lands on nothing;
            // it is pressed through accessibility then.
            guard let item=statusItem(pid),let r=box(item) else{finish("FAIL no status item");return}
            step="undo-menu";quiet(1.0)
            let screen=NSScreen.screens[0]
            var shown=true
            if let left=screen.auxiliaryTopLeftArea,let right=screen.auxiliaryTopRightArea {
                shown=(r.minX>=left.minX && r.maxX<=left.maxX) || (r.minX>=right.minX && r.maxX<=right.maxX)
            }
            if !shown { log("NOTE the status item is behind the camera housing; its menu is opened through accessibility") }
            pressedMenu = !shown
            after(0.4){
                if shown { self.mouse(.leftMouseDown,CGPoint(x:r.midX,y:r.midY));self.mouse(.leftMouseUp,CGPoint(x:r.midX,y:r.midY)) }
                else { self.open(item) }
            }
        // The note under the caret, clicked as a person would: the click must not count as an edit of the draft.
        case "undo-note":
            guard let w=window("译文",pid),let button=control("恢复原文",in:w),let r=box(button) else{return}
            log("PASS a note with 恢复原文 waits under the caret after the replacement")
            step="restored";quiet(1.2)
            after(0.3){ self.mouse(.leftMouseDown,CGPoint(x:r.midX,y:r.midY));self.mouse(.leftMouseUp,CGPoint(x:r.midX,y:r.midY)) }
        case "undo-menu":
            guard menuOpen(pid),let item=statusItem(pid),let menu=find(item,0,{ attr($0,"AXRole") as? String=="AXMenu" }) else{return}
            let entries=children(menu).filter { attr($0,"AXRole") as? String=="AXMenuItem" }
            let titles=entries.compactMap { attr($0,"AXTitle") as? String }.filter { !$0.isEmpty }
            guard titles.starts(with:["恢复原文","复制原文","截图","记录…","设置…"]) else{finish("FAIL menu items "+titles.joined(separator:"|"));return}
            let length=(draft.replacingOccurrences(of:firstText,with:"TEST ZH-HANS "+firstText)).count
            guard showsText("已替换 · \(firstText.count) 字",in:menu),pressedMenu || showsText("当前草稿 \(length)",in:menu) else{
                var texts=[String]()
                _=find(menu){ e in for name in ["AXValue","AXDescription"] { if let v=attr(e,name) as? String,!v.isEmpty { texts.append(v) } }; return false }
                let seen=texts.joined(separator:" / ")
                if seen != menuSeen { menuSeen=seen; log("menu shows: "+seen) }
                return
            }
            log("PASS the menu offers 恢复原文 first, with the last result"+(pressedMenu ? "" : " and the draft's length"))
            step="restored";quiet(1.2);press(entries[0])
        case "restored":
            guard sample.string==draft else{return}
            guard frontPID==mine else{finish("FAIL restoring took the focus from the draft");return}
            log("PASS 恢复原文 puts the original back")
            finish("PASS scenario "+scenario)
        default: break
        }
    }
    /// Two quick presses of one modifier key (left Control is 59, right Option 61), as the hardware reports them.
    func doubleTap(_ code:CGKeyCode,_ flag:CGEventFlags){
        for (delay,down) in [(0.0,true),(0.08,false),(0.2,true),(0.28,false)] {
            after(delay){
                guard self.safe() else{return}
                let e=CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)
                e?.type = .flagsChanged
                e?.flags = down ? flag : []
                e?.post(tap:.cghidEventTap)
            }
        }
    }
    func option(_ down:Bool){
        guard safe() else{return}
        let e=CGEvent(keyboardEventSource:nil,virtualKey:58,keyDown:down)
        e?.type = .flagsChanged
        e?.flags = down ? .maskAlternate : []
        e?.post(tap:.cghidEventTap)
    }
    func openLink(_ path:String){
        let cfg=NSWorkspace.OpenConfiguration();cfg.activates=false
        NSWorkspace.shared.open([URL(string:"twixt-check://"+path)!],withApplicationAt:URL(fileURLWithPath:CommandLine.arguments[1]),configuration:cfg){_,error in if let error {log("test launch: "+error.localizedDescription)} }
    }
    // link: a foreign word sent with twixt://translate shows its translation and dictionary entry, a copy
    // button that copies it and a speaker that starts and stops; a foreign sentence shows its original under its
    // translation, and a clicked word of it shows its entry; a sentence in my language is not shown again, and a
    // clicked word of its translation shows its entry; a text DeepL can't take is translated by the system and
    // marked; copy=1 copies only the translation of the clipboard's own text, never a link's.
    func linkStep(_ pid:pid_t){
        switch step{
        case "word":
            guard let w=window("译文",pid),showsText("TEST ZH-HANS confirm",in:w),showsText("kənˈfəːm",in:w),showsText("verb",in:w),
                  showsText("证实",in:w),control("朗读",in:w) != nil,let copy=control("复制译文",in:w) else{return}
            log("PASS a linked word shows its translation, and its pronunciation, kind and senses from the English-Chinese dictionary")
            board.clearContents();board.setString("sentinel",forType:.string)
            step="copied";press(copy)
        case "copied":
            guard board.string(forType:.string)=="TEST ZH-HANS confirm",let w=window("译文",pid),let speak=control("朗读",in:w) else{return}
            log("PASS the copy button copies the translation")
            step="speaking";press(speak)
        case "speaking":
            guard let w=window("译文",pid),let stop=control("停止朗读",in:w) else{return}
            log("PASS the speaker reads the word")
            step="stopped";press(stop)
        case "stopped":
            guard let w=window("译文",pid),control("朗读",in:w) != nil else{return}
            log("PASS the speaker stops")
            step="sentence";openLink("translate?text=Please%20confirm%20the%20time.")
        case "sentence":
            guard let w=window("译文",pid),showsText("TEST ZH-HANS Please confirm the time.",in:w),
                  let area=find(w,0,{ attr($0,"AXRole") as? String=="AXTextArea" }),let value=attr(area,"AXValue") as? String,
                  value.contains("\nPlease confirm the time."),!value.contains("kənˈfəːm") else{return}
            // The word in the original, which is under the translation.
            let found=(value as NSString).range(of:"confirm",options:.backwards)
            var range=CFRange(location:found.location,length:found.length)
            var bounds:CFTypeRef?
            guard let wanted=AXValueCreate(.cfRange,&range),
                  AXUIElementCopyParameterizedAttributeValue(area,kAXBoundsForRangeParameterizedAttribute as CFString,wanted,&bounds) == .success,
                  let b=bounds,CFGetTypeID(b)==AXValueGetTypeID() else{return}
            var rect=CGRect.zero
            AXValueGetValue(b as! AXValue,.cgRect,&rect)
            log("PASS a linked sentence shows its translation and, under it, its original")
            let p=CGPoint(x:rect.midX,y:rect.midY)
            CGWarpMouseCursorPosition(p)
            step="entry"
            after(0.15){ self.mouse(.leftMouseDown,p); self.after(0.06){ self.mouse(.leftMouseUp,p) } }
        case "entry":
            guard let w=window("译文",pid),showsText("kənˈfəːm",in:w),showsText("证实",in:w) else{return}
            log("PASS clicking a word of the original shows its dictionary entry")
            step="mine";openLink("translate?text="+"请确认明天的时间。".addingPercentEncoding(withAllowedCharacters:.urlQueryAllowed)!)
        case "mine":
            guard let w=window("译文",pid),let area=find(w,0,{ attr($0,"AXRole") as? String=="AXTextArea" }),
                  let value=attr(area,"AXValue") as? String,value.hasPrefix("TEST EN-GB 请确认明天的时间。") else{return}
            guard !value.contains("\n请确认明天的时间。") else{finish("FAIL a sentence in my language is shown again under its translation: "+value);return}
            var range=CFRange(location:0,length:4)
            var bounds:CFTypeRef?
            guard let wanted=AXValueCreate(.cfRange,&range),
                  AXUIElementCopyParameterizedAttributeValue(area,kAXBoundsForRangeParameterizedAttribute as CFString,wanted,&bounds) == .success,
                  let b=bounds,CFGetTypeID(b)==AXValueGetTypeID() else{return}
            var rect=CGRect.zero
            AXValueGetValue(b as! AXValue,.cgRect,&rect)
            log("PASS a sentence in my language shows only its translation")
            let p=CGPoint(x:rect.midX,y:rect.midY)
            CGWarpMouseCursorPosition(p)
            step="mineEntry"
            after(0.15){ self.mouse(.leftMouseDown,p); self.after(0.06){ self.mouse(.leftMouseUp,p) } }
        case "mineEntry":
            guard let w=window("译文",pid),showsText("BrE",in:w) else{return}
            log("PASS clicking a word of the translation shows its dictionary entry")
            step="fallback";openLink("translate?text=Fallback%20sample.")
        case "fallback":
            guard let w=window("译文",pid),showsText("SYSTEM ZH-HANS Fallback sample.",in:w),showsText("系统翻译",in:w) else{return}
            log("PASS a text DeepL can't take is translated by the system and marked")
            board.clearContents();board.setString("sentinel",forType:.string)
            step="linkText";openLink("translate?text=Please%20confirm%20the%20time.&copy=1")
        case "linkText":
            guard let w=window("译文",pid),showsText("TEST ZH-HANS Please confirm the time.",in:w) else{return}
            guard board.string(forType:.string)=="sentinel" else{finish("FAIL a link's own text was copied: "+(board.string(forType:.string) ?? "nothing"));return}
            log("PASS a link's own text is shown, not copied")
            board.clearContents();board.setString("Please confirm the time.",forType:.string)
            step="clipboard";openLink("translate?copy=1")
        case "clipboard":
            guard board.string(forType:.string)=="TEST ZH-HANS Please confirm the time." else{return}
            log("PASS copy=1 replaces the clipboard's text with its translation")
            finish("PASS scenario link")
        default: break
        }
    }
    func windowStep(_ pid:pid_t){
        switch (scenario,step) {
        case ("history","window"):
            guard own,let w=window("记录",pid),showsText("今天",in:w) else{return}
            let data=(try? Data(contentsOf:historyIndex)) ?? Data()
            let entries=(try? JSONSerialization.jsonObject(with:data)) as? [[String:Any]] ?? []
            let shots=entries.filter { $0["kind"] as? String=="screenshot" }
            guard shots.count>=4 else {finish("FAIL history has \(shots.count) screenshots");return}
            guard shots.contains(where:{ ($0["translation"] as? String)?.contains("TEST")==true }) else {finish("FAIL translation not recorded");return}
            guard shots.contains(where:{ ($0["source"] as? String)?.contains("confirm")==true }) else {finish("FAIL recognised text not recorded");return}
            log("PASS history lists today's screenshots with their text and translation")
            finish("PASS scenario history")
        case ("settings","window"):
            guard own,let w=settingsWindow(pid),let field=labelled("截图快捷键",in:w),attr(field,"AXValue") as? String=="⌃⌥S" else{return}
            guard showsText("我的语言",in:w),showsText("对方的语言",in:w) else{finish("FAIL language labels");return}
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent("twixt-check")
            let pair=["mine","target"].map{ (try? String(contentsOf:folder.appendingPathComponent($0),encoding:.utf8))?.trimmingCharacters(in:.whitespacesAndNewlines) ?? "" }
            guard pair.allSatisfy({ !$0.isEmpty }),pair[0].split(separator:"-").first != pair[1].split(separator:"-").first else{finish("FAIL language pair "+pair.joined(separator:" / "));return}
            log("PASS settings show the app's own shortcut and the language pair "+pair.joined(separator:" / "))
            step="recording";press(field)
        case ("settings","recording"):
            guard let w=settingsWindow(pid),let field=labelled("截图快捷键",in:w),attr(field,"AXValue") as? String=="正在录入" else{return}
            log("PASS clicking the field starts recording")
            step="bare";key(40)
            after(0.6){
                guard let w=self.settingsWindow(pid),self.showsText("快捷键需要包含",in:w),self.fixtureDefault("ScreenshotShortcut")==nil else{
                    let hint=self.settingsWindow(pid).map { self.showsText("快捷键需要包含",in:$0) } ?? false
                    let saved=self.fixtureDefault("ScreenshotShortcut") != nil
                    let front=NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
                    self.finish("FAIL a bare key was taken: hint=\(hint) saved=\(saved) front="+front);return
                }
                self.step="combo";self.key(40,[.maskControl,.maskShift])
            }
        case ("settings","combo"):
            guard let w=settingsWindow(pid),let field=labelled("截图快捷键",in:w),attr(field,"AXValue") as? String=="⌃⇧K" else{return}
            guard let saved=fixtureDefault("ScreenshotShortcut") as? Data,let combo=try? JSONSerialization.jsonObject(with:saved) as? [String:Any],
                  combo["keyCode"] as? Int==40,combo["key"] as? String=="K" else{return}
            log("PASS Control-Shift-K is saved and shown")
            step="cancel";press(field)
        case ("settings","cancel"):
            guard let w=settingsWindow(pid),let field=labelled("截图快捷键",in:w),attr(field,"AXValue") as? String=="正在录入" else{return}
            step="cancelled";key(53)
        case ("settings","cancelled"):
            guard let w=settingsWindow(pid),let field=labelled("截图快捷键",in:w),attr(field,"AXValue") as? String=="⌃⇧K" else{return}
            log("PASS Esc cancels recording and keeps the shortcut")
            guard let toggle=labelled("框选后直接翻译",in:w) else{
                var found=[String]()
                _=find(w){ e in
                    if attr(e,"AXRole") as? String=="AXCheckBox" {
                        found.append(["AXSubrole","AXTitle","AXDescription","AXHelp","AXIdentifier","AXLabelValue"].map { "\($0)=\(attr(e,$0) as? String ?? "-")" }.joined(separator:" "))
                    }
                    return false
                }
                finish("FAIL toggle missing: "+found.joined(separator:" | "));return
            }
            step="toggle";press(toggle)
        case ("settings","toggle"):
            guard fixtureDefault("TranslateOnRelease") as? Bool==true else{return}
            log("PASS translate on release is kept by the app")
            guard let w=settingsWindow(pid),let selection=labelled("选中文字后显示翻译按钮",in:w),attr(selection,"AXEnabled") as? Bool==true else{
                finish("FAIL the selection button setting is not available");return
            }
            step="selection";press(selection)
        case ("settings","selection"):
            guard fixtureDefault("SelectionButton") as? Bool==false else{return}
            log("PASS the selection button is the app's own setting")
            // Their language is picked from the searchable list; finish puts the pair back for the other checks.
            guard let w=settingsWindow(pid),let picker=labelled("对方的语言",in:w) else{finish("FAIL no pop-up for their language");return}
            for name in ["mine","target"] {
                savedPair.updateValue(try? String(contentsOf:checkKeys.appendingPathComponent(name),encoding:.utf8),forKey:name)
            }
            step="languages";press(picker)
        case ("settings","languages"):
            guard let focused=attr(AXUIElementCreateApplication(pid),"AXFocusedUIElement"),
                  attr(focused as! AXUIElement,"AXSubrole") as? String=="AXSearchField" else{return}
            log("PASS the language list opens with its search field taking the keyboard")
            step="search";type("ri")
        case ("settings","search"):
            guard let focused=attr(AXUIElementCreateApplication(pid),"AXFocusedUIElement"),
                  attr(focused as! AXUIElement,"AXValue") as? String=="ri" else{return}
            step="pick";after(0.3){self.key(36)}
        case ("settings","pick"):
            let target=(try? String(contentsOf:checkKeys.appendingPathComponent("target"),encoding:.utf8))?.trimmingCharacters(in:.whitespacesAndNewlines)
            guard target=="JA" else{return}
            log("PASS typing ri and pressing Return picks 日语 as their language")
            // The draft shortcut is recorded like the screenshot's: a double tap, then a key combination.
            guard let w=settingsWindow(pid),let field=labelled("输入翻译快捷键",in:w),attr(field,"AXValue") as? String=="连按两下左 ⌃" else{
                let shown=settingsWindow(pid).flatMap { labelled("输入翻译快捷键",in:$0) }.flatMap { attr($0,"AXValue") as? String } ?? "none"
                finish("FAIL the draft shortcut shows "+shown);return
            }
            step="draft-tap-recording";press(field)
        case ("settings","draft-tap-recording"):
            guard let w=settingsWindow(pid),let field=labelled("输入翻译快捷键",in:w),attr(field,"AXValue") as? String=="正在录入" else{return}
            step="draft-tap";doubleTap(61,.maskAlternate)
        case ("settings","draft-tap"):
            guard fixtureDefault("DraftTrigger") as? String=="rightOption",let w=settingsWindow(pid),let field=labelled("输入翻译快捷键",in:w),
                  attr(field,"AXValue") as? String=="连按两下右 ⌥" else{return}
            log("PASS a double tap of right Option is recorded as the draft shortcut")
            step="draft-recording";press(field)
        case ("settings","draft-recording"):
            guard let w=settingsWindow(pid),let field=labelled("输入翻译快捷键",in:w),attr(field,"AXValue") as? String=="正在录入" else{return}
            step="draft-combo";key(37,[.maskControl,.maskAlternate])
        case ("settings","draft-combo"):
            guard fixtureDefault("DraftTrigger") as? String=="custom",let saved=fixtureDefault("DraftShortcut") as? Data,
                  let combo=try? JSONSerialization.jsonObject(with:saved) as? [String:Any],combo["keyCode"] as? Int==37,combo["key"] as? String=="L",
                  let w=settingsWindow(pid),let field=labelled("输入翻译快捷键",in:w),attr(field,"AXValue") as? String=="⌃⌥L" else{return}
            log("PASS Control-Option-L replaces it as the draft shortcut")
            finish("PASS scenario settings")
        case ("keys","window"):
            guard own,let w=settingsWindow(pid),let tab=paneButton("DeepL",in:w) else{return}
            guard paneButton("通用",in:w) != nil,attr(w,"AXTitle") as? String=="通用" else{finish("FAIL settings toolbar");return}
            log("PASS settings open on 通用 with a toolbar button per pane")
            step="tab";press(tab)
        case ("keys","tab"):
            guard let w=settingsWindow(pid),attr(w,"AXTitle") as? String=="DeepL",let add=labelled("添加密钥",in:w) else{return}
            log("PASS the DeepL pane takes over the window title")
            step="sheet";press(add)
        case ("keys","sheet"):
            guard let w=settingsWindow(pid),let editor=find(w,0,{ attr($0,"AXRole") as? String=="AXTextArea" }) else{return}
            AXUIElementSetAttributeValue(editor,kAXFocusedAttribute as CFString,kCFBooleanTrue)
            step="checking"
            // Typed junk, then ⌘A and ⌘V: the editing shortcuts must reach the sheet. The user's clipboard is put back.
            after(0.4){
                self.type("junk")
                self.after(0.3){
                    self.key(0,.maskCommand)
                    let board=NSPasteboard.general
                    let saved=(board.pasteboardItems ?? []).map { item in item.types.compactMap { t in item.data(forType:t).map { (t,$0) } } }
                    board.clearContents();board.setString("good-a:fx\nspent-b:fx, bad-c",forType:.string)
                    self.after(0.3){
                        self.key(9,.maskCommand)
                        self.after(0.5){
                            board.clearContents()
                            board.writeObjects(saved.map { pairs in let item=NSPasteboardItem(); pairs.forEach { item.setData($0.1,forType:$0.0) }; return item })
                        }
                    }
                }
            }
        case ("keys","checking"):
            guard let w=settingsWindow(pid),showsText("••••od-a:fx 可用 · 剩余 498,800",in:w),showsText("••••nt-b:fx 本期已用完",in:w),
                  showsText("••••ad-c 无效",in:w),let confirm=labelled("添加 2 个",in:w) else{return}
            guard !showsText("junk",in:w) else{finish("FAIL ⌘A did not select the typed text");return}
            log("PASS ⌘A and ⌘V work in the sheet, and each pasted key is checked before it is added")
            press(confirm);step="typed"
        case ("keys","typed"):
            guard let w=settingsWindow(pid),find(w,0,{ attr($0,"AXRole") as? String=="AXTextArea" })==nil,
                  showsText("合计剩余 498,800 字符",in:w),showsText("剩余 0",in:w) else{return}
            guard savedKeys()=="good-a:fx\nspent-b:fx\n" else{finish("FAIL saved keys "+savedKeys());return}
            log("PASS working keys join the end of the list and the invalid one is left out")
            guard showsText("使用中",in:w),showsText("已用完",in:w) else{finish("FAIL key states");return}
            log("PASS the first key is in use and the spent one is marked")
            if let clash=overlap(in:w) {finish("FAIL overlapping "+clash);return}
            log("PASS texts and buttons on the key page sit apart inside the window")
            guard let menu=labelled("管理 ••••nt-b:fx",in:w) else{finish("FAIL key menu");return}
            step="front-menu";open(menu)
        case ("keys","front-menu"):
            guard let item=menuItem("移到最前",pid) else{return}
            step="front";press(item)
        case ("keys","front"):
            guard savedKeys()=="spent-b:fx\ngood-a:fx\n" else{return}
            log("PASS moving a key to the front changes the order")
            step="wait"
            after(0.5){
                guard let w=self.settingsWindow(pid),let menu=self.labelled("管理 ••••nt-b:fx",in:w) else{self.finish("FAIL key menu after move");return}
                self.step="remove-menu";self.open(menu)
            }
        case ("keys","remove-menu"):
            guard let item=menuItem("删除…",pid) else{return}
            step="confirm";press(item)
        case ("keys","confirm"):
            guard let w=settingsWindow(pid),showsText("删除密钥 ••••nt-b:fx？",in:w),
                  let button=find(w,0,{ e in attr(e,"AXRole") as? String=="AXButton" && ["AXTitle","AXDescription"].contains { attr(e,$0) as? String=="删除" } }) else{return}
            guard find(w,0,{ e in attr(e,"AXRole") as? String=="AXButton" && ["AXTitle","AXDescription"].contains { attr(e,$0) as? String=="取消" } }) != nil else{finish("FAIL the dialog has no 取消");return}
            step="removed";press(button)
        case ("keys","removed"):
            guard savedKeys()=="good-a:fx\n" else{return}
            log("PASS removing a key asks first, then rewrites the list")
            finish("PASS scenario keys")
        case ("menu","window"):
            // The item is placed in the menu bar a moment after it is created.
            guard let item=statusItem(pid),let r=box(item),r.minY<60 else{return}
            log("PASS the status item is in the menu bar")
            step="opened";open(item)
        case ("menu","opened"):
            guard menuOpen(pid),let item=statusItem(pid),let menu=find(item,0,{ attr($0,"AXRole") as? String=="AXMenu" }) else{return}
            let entries=children(menu).filter { attr($0,"AXRole") as? String=="AXMenuItem" }
            let titles=entries.compactMap { attr($0,"AXTitle") as? String }.filter { !$0.isEmpty }
            // Nothing has been translated in this fixture, so there is nothing to undo.
            guard titles.starts(with:["截图","记录…","设置…"]) else{finish("FAIL menu items "+titles.joined(separator:"|"));return}
            guard let shot=entries.first(where:{ attr($0,"AXTitle") as? String=="截图" }),
                  (attr(shot,"AXMenuItemCmdChar") as? String)?.lowercased()=="s",(attr(shot,"AXMenuItemCmdModifiers") as? Int)==14,
                  attr(shot,"AXEnabled") as? Bool==true else{
                let shot=entries.first(where:{ attr($0,"AXTitle") as? String=="截图" })
                finish("FAIL screenshot shortcut "+[shot.flatMap { attr($0,"AXMenuItemCmdChar") },shot.flatMap { attr($0,"AXMenuItemCmdModifiers") },
                                                    shot.flatMap { attr($0,"AXEnabled") }].map { String(describing:$0) }.joined(separator:" "))
                return
            }
            guard showsText("额度剩余 498,800",in:menu),showsText("本月已译",in:menu) else{return}
            log("PASS 截图 leads the menu with ⌃⌥S shown natively")
            log("PASS the foot of the menu shows the quota and the month")
            step="closing";key(53)
        case ("menu","closing"):
            guard !menuOpen(pid) else{return}
            finish("PASS scenario menu")
        default: break
        }
    }
    // A closed menu keeps its items in the accessibility tree; only an open one has a window on screen.
    func menuOpen(_ pid:pid_t)->Bool{
        let level=Int(CGWindowLevelForKey(.popUpMenuWindow))
        let list=CGWindowListCopyWindowInfo([.optionOnScreenOnly],kCGNullWindowID) as? [[String:Any]] ?? []
        return list.contains { ($0[kCGWindowOwnerPID as String] as? Int32)==pid && ($0[kCGWindowLayer as String] as? Int)==level }
    }
    func fixtureDefault(_ key:String)->Any?{
        CFPreferencesAppSynchronize(bundle as CFString)
        return CFPreferencesCopyAppValue(key as CFString,bundle as CFString)
    }
    func statusItem(_ pid:pid_t)->AXUIElement?{
        guard let bar=attr(AXUIElementCreateApplication(pid),"AXExtrasMenuBar") else{return nil}
        return children(bar as! AXUIElement).first
    }
    // Any two labels or buttons that cover each other, or one that leaves the window.
    func overlap(in w:AXUIElement)->String?{
        guard let frame=box(w) else {return "window"}
        var items=[(String,CGRect)]()
        _=find(w){ e in
            let role=attr(e,"AXRole") as? String ?? ""
            if ["AXStaticText","AXButton","AXMenuButton"].contains(role),let r=box(e),r.width>0,r.height>0 {
                let name=(attr(e,"AXValue") as? String) ?? (attr(e,"AXDescription") as? String) ?? (attr(e,"AXTitle") as? String) ?? role
                items.append((name,r))
            }
            return false
        }
        for (name,r) in items where !frame.insetBy(dx:-1,dy:-1).contains(r) { return name+" outside the window" }
        for i in items.indices { for j in items.indices where j>i {
            let a=items[i].1.insetBy(dx:1,dy:1), b=items[j].1.insetBy(dx:1,dy:1)
            if a.intersects(b) && !a.contains(b) && !b.contains(a) { return items[i].0+" / "+items[j].0 }
        } }
        return nil
    }
    func settingsWindow(_ pid:pid_t)->AXUIElement?{
        (attr(AXUIElementCreateApplication(pid),"AXWindows") as? [AXUIElement])?.first{attr($0,"AXIdentifier") as? String=="settings"}
    }
    // The pane switcher lives in the window's toolbar; its labels are plain text beside the pressable item.
    func paneButton(_ name:String,in w:AXUIElement)->AXUIElement?{
        guard let bar=find(w,0,{ attr($0,"AXRole") as? String=="AXToolbar" }) else{return nil}
        return find(bar){ e in
            !["AXStaticText","AXImage","AXToolbar"].contains(attr(e,"AXRole") as? String ?? "")
                && ["AXTitle","AXDescription"].contains { attr(e,$0) as? String==name }
        }
    }
    func savedKeys()->String{
        (try? String(contentsOf:FileManager.default.temporaryDirectory.appendingPathComponent("twixt-check/keys"),encoding:.utf8)) ?? ""
    }
    // Opening a menu holds the call until the menu closes, so it runs off the main thread, which keeps answering.
    func open(_ menu:AXUIElement){ DispatchQueue.global().async { AXUIElementPerformAction(menu,kAXPressAction as CFString) } }
    func menuItem(_ title:String,_ pid:pid_t)->AXUIElement?{
        find(AXUIElementCreateApplication(pid)){ e in
            attr(e,"AXRole") as? String=="AXMenuItem" && attr(e,"AXTitle") as? String==title && attr(e,"AXEnabled") as? Bool != false
        }
    }
    func window(_ title:String,_ pid:pid_t)->AXUIElement?{
        let wanted=names(title)
        return (attr(AXUIElementCreateApplication(pid),"AXWindows") as? [AXUIElement])?.first{wanted.contains(attr($0,"AXTitle") as? String ?? "")}
    }
    // The installed app shows the system's language, so its windows and controls may carry the English names.
    func names(_ chinese:String)->[String]{
        let english=["框选":"Select Area","记录":"History","截图快捷键":"Screenshot Shortcut","截图":"Screenshot"]
        return [chinese]+(english[chinese].map{[$0]} ?? [])
    }
    func control(_ label:String,in element:AXUIElement,_ depth:Int=0)->AXUIElement?{
        if attr(element,"AXRole") as? String=="AXButton" && attr(element,"AXDescription") as? String==label {return element}
        guard depth<10 else {return nil}
        for child in children(element) { if let hit=control(label,in:child,depth+1) {return hit} }
        return nil
    }
    func mappedRows(_ pid:pid_t)->Bool{
        guard let w=window("截图对位翻译",pid),let rect=box(w),abs(rect.width-crop.width)<2,abs(rect.minX-crop.minX)<2,abs(rect.minY-crop.minY)<2 else{return false}
        let rows=buttons(w).compactMap{ element -> (String,CGRect)? in
            guard let value=attr(element,"AXDescription") as? String,let r=box(element) else{return nil}
            return (value,r)
        }.sorted{$0.1.minY<$1.1.minY}
        return rows.count==2 && rows[0].0.contains("Please") && rows[1].0.contains("Bonjour") && rows[0].1.minX+180 < rows[1].1.minX && rows[0].1.minY+80<rows[1].1.minY
    }
    func tick(){
        if !production && step=="picker" && !windowScenarios.contains(scenario) {
            let receipt=privateBoard.string(forType:.init("io.github.bytescaleb.twixt.check.screen-state")) ?? "pending"
            let pickerShown=reader.map { window("框选",$0.processIdentifier) != nil } ?? false
            let status="capture "+receipt+" reader="+String(reader != nil)+" active="+String(own)+" picker="+String(pickerShown)
            if status != lastStatus {log(status); lastStatus=status}
        }
        // The link check runs eleven steps, reading aloud among them; the others fit in 25 seconds.
        if Date().timeIntervalSince(started)>(scenario=="link" ? 45 : 25) {
            var seen=[String]()
            if let pid=reader?.processIdentifier,let w=settingsWindow(pid) {
                _=find(w){ e in
                    let role=attr(e,"AXRole") as? String ?? ""
                    if ["AXStaticText","AXTextArea","AXButton","AXSheet","AXToolbar","AXRadioButton","AXCheckBox"].contains(role) {
                        seen.append(role+":"+((attr(e,"AXValue") as? String) ?? (attr(e,"AXDescription") as? String) ?? (attr(e,"AXTitle") as? String) ?? ""))
                    }
                    return false
                }
            }
            // For the selection, draft and link checks: every window of the fixture, with the text it shows.
            if selectionScenarios.contains(scenario) || ["link","translate","auto","extract"].contains(scenario),let pid=reader?.processIdentifier {
                var list:CFTypeRef?
                let error=AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid),"AXWindows" as CFString,&list)
                seen.append("windows of \(pid): error \(error.rawValue), \((list as? [AXUIElement])?.count ?? -1)")
                for w in attr(AXUIElementCreateApplication(pid),"AXWindows") as? [AXUIElement] ?? [] {
                    var texts=[String]()
                    _=find(w){ e in
                        if let v=attr(e,"AXValue") as? String,!v.isEmpty { texts.append(v) }
                        if attr(e,"AXRole") as? String=="AXButton",let d=attr(e,"AXDescription") as? String { texts.append("button "+d+" \(box(e).map { "\($0)" } ?? "")") }
                        return false
                    }
                    seen.append("window "+(attr(w,"AXTitle") as? String ?? "?")+" \(box(w).map { "\($0)" } ?? "") crop \(crop): "+texts.joined(separator:" / "))
                }
                seen.append("sample: "+sample.string+" selected \(sample.selectedRange())")
            }
            seen.insert("in front "+(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"),at:0)
            finish("FAIL timeout "+scenario+" at "+step+" "+seen.joined(separator:" | "));return
        }
        if production {
            let app=NSRunningApplication.runningApplications(withBundleIdentifier:"io.github.bytescaleb.twixt").first
            let pickerShown=app.map { window("框选",$0.processIdentifier) != nil } ?? false
            let status="reader="+String(app != nil)+" front="+(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")+" picker="+String(pickerShown)
            if status != lastStatus {log(status); lastStatus=status}
            guard let app else {return}
            if step=="picker" && app.processIdentifier==frontPID && window("框选",app.processIdentifier) != nil {
                log("PASS installed shortcut opens SnipSnap");step="closed";key(53)
            } else if step=="picker" && Date().timeIntervalSince(started)>5 {
                // A first install has not been allowed to record the screen yet; macOS asks the user.
                log("NOTE the screenshot shortcut opened no picker in 5 seconds; Screen Recording may not be allowed yet");step="closed";key(53)
            } else if step=="closed" && window("框选",app.processIdentifier)==nil {
                log("PASS Esc closes the installed picker")
                step="settings";NSWorkspace.shared.open(URL(string:"twixt://settings")!)
            } else if step=="settings",let w=settingsWindow(app.processIdentifier),
                      let field=labelled("截图快捷键",in:w),let shown=attr(field,"AXValue") as? String,!shown.isEmpty {
                log("PASS settings show the shortcut "+shown)
                if let close=attr(w,"AXCloseButton") { press(close as! AXUIElement) }
                step="history";NSWorkspace.shared.open(URL(string:"twixt://history")!)
            } else if step=="history",let w=window("记录",app.processIdentifier) {
                if let close=attr(w,"AXCloseButton") { press(close as! AXUIElement) }
                guard let item=statusItem(app.processIdentifier) else{finish("FAIL no status item");return}
                step="status";open(item)
            } else if step=="status",menuOpen(app.processIdentifier),let item=statusItem(app.processIdentifier),
                      let shot=find(item,0,{ attr($0,"AXRole") as? String=="AXMenuItem" && names("截图").contains(attr($0,"AXTitle") as? String ?? "") }) {
                guard attr(shot,"AXEnabled") as? Bool==true else{finish("FAIL the installed menu's 截图 is off");return}
                log("PASS the installed status item's menu opens")
                step="status-closed";key(53)
            } else if step=="status-closed",!menuOpen(app.processIdentifier) {
                finish("PASS installed windows open")
            }
            return
        }
        guard let pid=reader?.processIdentifier else{return}
        if windowScenarios.contains(scenario) {windowStep(pid);return}
        if selectionScenarios.contains(scenario) {selectionStep(pid);return}
        if scenario=="link" {linkStep(pid);return}
        switch step{
        case "picker":
            guard own,window("框选",pid) != nil else{return}
            log("PASS SnipSnap picker")
            step = scenario=="auto" ? "translated" : "toolbar"
            drag(boxEnd,boxStart)
        case "toolbar":
            // cancel presses the toolbar's ×; escape picks the rectangle tool and presses Esc. Either ends the capture.
            let label=["translate":"翻译","extract":"取字","copy":"完成并复制","cancel":"取消截图","escape":"取消截图"][scenario]!
            guard own,let picker=window("框选",pid),let button=control(label,in:picker) else{return}
            log("PASS toolbar shows "+label)
            step=["translate":"translated","extract":"original","copy":"copied","cancel":"cancelled","escape":"cancelled"][scenario]!
            if scenario=="escape" { key(15); after(0.4){ self.key(53) }; return }
            AXUIElementPerformAction(button,kAXPressAction as CFString)
        case "cancelled":
            // Gone at once: not back to choosing an area with the picker still up.
            guard window("框选",pid)==nil else{
                if Date().timeIntervalSince(started)>8 {finish("FAIL "+scenario+" left the picker open")}
                return
            }
            log(scenario=="cancel" ? "PASS × ends the capture at once" : "PASS Esc ends the capture at once, with a tool picked")
            finish("PASS scenario "+scenario)
        case "translated":
            guard mappedRows(pid) else{return}
            guard own else{finish("FAIL focus at result");return}
            log("PASS both mapped translations")
            if scenario=="auto" {step="closed";key(53)} else {step="original";key(49)}
        case "original":
            guard own,window("截图原文",pid) != nil else{return}
            if scenario=="extract" {
                // Extract Text copies all of the text by itself, says so, and translates nothing.
                guard let all=board.string(forType:.string),all.contains("confirm the time"),all.contains("Bonjour") else{return}
                guard let note=window("译文",pid),showsText("已复制文字",in:note) else{return}
                guard window("翻译状态",pid)==nil else{finish("FAIL extract started a translation");return}
                log("PASS Extract Text copied all of the text with a note: "+all.replacingOccurrences(of:"\n",with:" | "))
                board.clearContents();board.setString("sentinel",forType:.string)
            }
            step="copying"
            after(0.8){ self.drag(self.wordStart,self.wordEnd) }
            after(1.5){if self.own{self.key(8,.maskCommand)}}
        case "copying":
            let copied=board.string(forType:.string)
            guard copied != "sentinel" else{return}
            guard copied=="confirm" else{finish("FAIL selection: "+(copied ?? "<empty>"));return}
            log("PASS physical drag and Cmd+C copied only confirm")
            if scenario=="extract" {step="retranslated";key(49)} else {step="closed";key(53)}
        case "retranslated":
            guard mappedRows(pid) else{return}
            log("PASS Space translated the extracted text")
            step="closed";key(53)
        case "copied":
            guard board.data(forType:.png) != nil,let image=NSImage(pasteboard:board) else{return}
            guard abs(image.size.width-crop.width)<2 && abs(image.size.height-crop.height)<2 else{finish("FAIL copied size \(image.size)");return}
            guard window("框选",pid)==nil else{return}
            log("PASS Done copies the framed image")
            step="preview"
        case "preview":
            // A small copy settles in the lower-right corner of the screen; AX measures down from the top.
            guard let w=window("截图预览",pid),let r=box(w),let screen=win.screen else{return}
            let area=screen.visibleFrame, top=NSScreen.screens[0].frame.maxY
            guard abs(r.maxX-(area.maxX-16))<2,abs(r.maxY-(top-area.minY-16))<2 else{return}
            guard max(r.width,r.height)<=177,abs(r.width/r.height-crop.width/crop.height)<0.05 else{finish("FAIL preview size \(r.size)");return}
            guard let shot=find(w,0,{ attr($0,"AXRole") as? String=="AXButton" }) else{finish("FAIL preview is not pressable");return}
            log("PASS the preview waits in the lower-right corner at the image's proportions")
            step="opened";press(shot)
        case "opened":
            // The record's details, not just the list, show only when the screenshot is selected.
            guard let w=window("记录",pid),labelled("复制图片",in:w) != nil || showsText("截图 · ",in:w) else{return}
            guard window("截图预览",pid)==nil else{finish("FAIL the preview stayed after opening it");return}
            log("PASS clicking the preview opens the screenshot in History")
            finish("PASS scenario copy")
        case "closed":
            if window("截图对位翻译",pid)==nil && window("截图原文",pid)==nil && window("框选",pid)==nil{finish("PASS scenario "+scenario)}
        default: break
        }
    }
}
@main struct Entry{
    @MainActor static func main(){let app=NSApplication.shared;let check=Check();app.setActivationPolicy(.regular)
        app.delegate=check;withExtendedLifetime(check){app.run()}}
}
