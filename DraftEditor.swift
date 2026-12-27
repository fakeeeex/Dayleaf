import AppKit
import SwiftUI

/// One editor survives height changes and preview transitions, including IME composition.
struct DraftEditor:NSViewRepresentable {
    @Binding var text:String
    @Binding var focus:Bool
    @Binding var composing:Bool

    final class Editor:NSTextView {
        var wantsFocus:(()->Bool)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {requestFocus()}
        }
        func requestFocus() {
            guard wantsFocus?()==true else {return}
            DispatchQueue.main.async { [weak self] in
                guard let self,self.wantsFocus?()==true,let window=self.window,
                      window.attachedSheet==nil,window.firstResponder !== self else {return}
                window.makeFirstResponder(self)
            }
        }
        var onFocus:((Bool)->Void)?
        var onComposition:((Bool)->Void)?
        override func becomeFirstResponder()->Bool {
            let ok=super.becomeFirstResponder()
            if ok {onFocus?(true)}
            return ok
        }
        override func resignFirstResponder()->Bool {
            let ok=super.resignFirstResponder()
            if ok {onFocus?(false)}
            return ok
        }
        override func setMarkedText(_ string:Any,selectedRange:NSRange,replacementRange:NSRange) {
            super.setMarkedText(string,selectedRange:selectedRange,replacementRange:replacementRange)
            onComposition?(hasMarkedText())
        }
        override func unmarkText() {
            super.unmarkText()
            onComposition?(false)
        }
    }
    final class Coordinator:NSObject,NSTextViewDelegate {
        var parent:DraftEditor
        init(_ parent:DraftEditor){self.parent=parent}
        func textDidChange(_ notification:Notification) {
            guard let view=notification.object as? Editor else {return}
            parent.composing=view.hasMarkedText()
            if parent.text != view.string {parent.text=view.string}
        }
    }
    func makeCoordinator()->Coordinator {Coordinator(self)}
    func makeNSView(context:Context)->NSScrollView {
        let scroll=NSScrollView()
        scroll.borderType = .noBorder
        scroll.drawsBackground=false
        scroll.hasHorizontalScroller=false
        scroll.hasVerticalScroller=true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers=true
        scroll.verticalScrollElasticity = .automatic
        let view=Editor(frame:NSRect(origin:.zero,size:scroll.contentSize))
        view.isRichText=false
        view.importsGraphics=false
        view.allowsUndo=true
        view.drawsBackground=false
        view.font = .systemFont(ofSize:16)
        view.textColor = .labelColor
        view.textContainerInset=NSSize(width:0,height:2)
        view.autoresizingMask = [.width]
        view.minSize = .zero
        view.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable=true
        view.isHorizontallyResizable=false
        view.textContainer?.containerSize=NSSize(width:scroll.contentSize.width,height:CGFloat.greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView=true
        view.setAccessibilityLabel("待办输入，回车换行，Command 回车发送")
        view.delegate=context.coordinator
        view.wantsFocus={ [weak c=context.coordinator] in c?.parent.focus==true }
        view.onFocus={ [weak c=context.coordinator,weak view] focused in
            DispatchQueue.main.async {
                guard let c,let view,let window=view.window,(window.firstResponder===view)==focused else {return}
                c.parent.focus=focused
            }
        }
        view.onComposition={ [weak c=context.coordinator,weak view] marked in
            guard let c,let view else {return}
            c.parent.composing=marked
            if !marked && c.parent.text != view.string {c.parent.text=view.string}
        }
        scroll.documentView=view
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context) {
        context.coordinator.parent=self
        guard let view=scroll.documentView as? Editor else {return}
        if !view.hasMarkedText() && view.string != text {
            view.string=text
            view.setSelectedRange(NSRange(location:0,length:0))
            view.scrollToBeginningOfDocument(nil)
            view.undoManager?.removeAllActions(withTarget:view)
        }
        if focus && scroll.window?.firstResponder !== view {view.requestFocus()}
    }
    func sizeThatFits(_ proposal:ProposedViewSize,nsView:NSScrollView,context:Context)->CGSize? {
        guard let width=proposal.width,let height=proposal.height,width.isFinite,height.isFinite else {return nil}
        return CGSize(width:width,height:height)
    }
}
