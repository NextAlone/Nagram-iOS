import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramPresentationData
import ComponentFlow
import ComponentDisplayAdapters
import TabBarComponent
import TabBarLayout
import GlassControls
import NagramSettings

// MARK: NAGRAM — root tab identities remain available when Reduce Motion removes their animations.
private let nagramRootTabIdentifierPrefix = "nagram.tab."

public extension UITabBarItem {
    var nagramBottomBarItemId: NagramBottomBarItemId? {
        get {
            guard let identifier = self.accessibilityIdentifier, identifier.hasPrefix(nagramRootTabIdentifierPrefix) else {
                return nil
            }
            return NagramBottomBarItemId(rawValue: String(identifier.dropFirst(nagramRootTabIdentifierPrefix.count)))
        }
        set {
            self.accessibilityIdentifier = newValue.map { nagramRootTabIdentifierPrefix + $0.rawValue }
        }
    }
}

final class TabBarControllerNode: ASDisplayNode {
    private struct Params: Equatable {
        let layout: ContainerViewLayout
        let toolbar: Toolbar?
        let isTabBarHidden: Bool
        let currentControllerSearchState: ViewController.TabBarSearchState?
        /// The side placement depends on it, and with it the bottom inset the tab gets.
        let itemCount: Int
        let nagramBottomBarSettings: NagramBottomBarSettings
        let nagramGlassTransparencySettings: GlassOverlayTransparencySettings // MARK: NAGRAM
        let nagramReduceTransparencyEnabled: Bool // MARK: NAGRAM

        init(
            layout: ContainerViewLayout,
            toolbar: Toolbar?,
            isTabBarHidden: Bool,
            currentControllerSearchState: ViewController.TabBarSearchState?,
            itemCount: Int,
            nagramBottomBarSettings: NagramBottomBarSettings,
            nagramGlassTransparencySettings: GlassOverlayTransparencySettings, // MARK: NAGRAM
            nagramReduceTransparencyEnabled: Bool // MARK: NAGRAM
        ) {
            self.layout = layout
            self.toolbar = toolbar
            self.isTabBarHidden = isTabBarHidden
            self.currentControllerSearchState = currentControllerSearchState
            self.itemCount = itemCount
            self.nagramBottomBarSettings = nagramBottomBarSettings
            self.nagramGlassTransparencySettings = nagramGlassTransparencySettings
            self.nagramReduceTransparencyEnabled = nagramReduceTransparencyEnabled
        }
    }
    
    private struct LayoutResult {
        let params: Params
        let bottomInset: CGFloat?
        
        init(params: Params, bottomInset: CGFloat?) {
            self.params = params
            self.bottomInset = bottomInset
        }
    }
    
    private final class View: UIView {
        var onLayout: (() -> Void)?
        
        override func layoutSubviews() {
            super.layoutSubviews()
            
            self.onLayout?()
        }
        
        // MARK: NAGRAM
        var onDidMoveToWindow: (() -> Void)?
        
        override func didMoveToWindow() {
            super.didMoveToWindow()
            
            self.onDidMoveToWindow?()
        }
    }
    
    private var theme: PresentationTheme
    private var strings: PresentationStrings
    private let itemSelected: (UITabBarItem, Bool, [ASDisplayNode]) -> Void
    private let itemHasDoubleTapAction: (UITabBarItem) -> Bool
    private let itemDoubleTapped: (UITabBarItem) -> Void
    private let contextAction: (UITabBarItem, ContextExtractedContentContainingView, ContextGesture) -> Void
    
    // MARK: NAGRAM — recreate native glass after restoring empty bottom-bar content.
    private var tabBarView = ComponentView<Empty>()
    private var tabBarContentState: (hasItems: Bool, hasContent: Bool)?
    private(set) var nagramBottomTabBarHeight: CGFloat?
    private var needsTabBarRecreation = false
    // MARK: NAGRAM — native glass that enters the window while the bar is hidden below the screen stays blank when
    // the bar is shown again (the settings search hides it, and a pushed search result removes the tab controller from
    // the window until it is popped). Recreate it when it is next shown.
    private var tabBarEnteredWindowHidden = false
    
    private let disabledOverlayNode: ASDisplayNode
    private var toolbar: ComponentView<Empty>?
    private let toolbarActionSelected: (ToolbarActionOption) -> Void
    private let disabledPressed: () -> Void
    private let activateSearch: () -> Void
    private let deactivateSearch: () -> Void
    
    private(set) var tabBarItems: [TabBarNodeItem] = []
    private(set) var selectedIndex: Int = 0

    private weak var currentController: ViewController?
    
    private var layoutResult: LayoutResult?
    /// What the last layout pass applied to the bar; its placement is nil while the bar is horizontal.
    private var appliedPlacement: TabBarAppliedPlacement?
    private var isUpdateRequested: Bool = false
    private var isChangingSelectedIndex: Bool = false
    
    /// `isInPlace`: the controller's node is already in the hierarchy beside the previous one's (`insertNeighbourController`,
    /// after a swipe between tabs) and stays there: inserting it again would take its view out and put it back.
    func setCurrentController(_ controller: ViewController?, isInPlace: Bool = false) -> () -> Void {
        guard controller !== self.currentController else {
            return {}
        }
        
        let previousNode = self.currentController?.displayNode
        self.currentController = controller
        if let currentControllerNode = self.currentController?.displayNode {
            if !(isInPlace && currentControllerNode.supernode === self) {
                if let previousNode {
                    self.insertSubnode(currentControllerNode, aboveSubnode: previousNode)
                } else {
                    self.insertSubnode(currentControllerNode, at: 0)
                }
            }
            if let tabBarView = self.tabBarView.view {
                self.view.bringSubviewToFront(tabBarView)
            }
        }
        
        return { [weak self, weak previousNode] in
            if previousNode !== self?.currentController?.displayNode {
                previousNode?.removeFromSupernode()
            }
        }
    }
    
    /// Puts the content of a tab next to the current one into the hierarchy for a swipe between tabs: right above the
    /// current tab's content (the two are side by side), so under the bar.
    func insertNeighbourController(_ controller: ViewController) {
        let neighbourNode = controller.displayNode
        if let currentNode = self.currentController?.displayNode, currentNode !== neighbourNode, currentNode.supernode === self {
            self.insertSubnode(neighbourNode, aboveSubnode: currentNode)
        } else {
            self.insertSubnode(neighbourNode, at: 0)
        }
    }
    
    /// The bottom inset the last layout pass gave the current tab; nil before one, and when the tab keeps its own.
    var currentBottomInset: CGFloat? {
        return self.layoutResult?.bottomInset
    }

    var currentSearchNode: ASDisplayNode? {
        if let tabBarComponentView = self.tabBarView.view as? TabBarComponent.View {
            return tabBarComponentView.currentSearchNode
        }
        return nil
    }

    // MARK: NAGRAM
    var nagramCanActivateSearch: Bool {
        // The vertical bar lays out no search.
        return !self.tabBarHidden && self.currentController?.toolbar == nil && self.appliedPlacement?.placement == nil && NagramSettings.shared.bottomBarSettings.isVisible(.search)
    }
    
    init(theme: PresentationTheme, strings: PresentationStrings, itemSelected: @escaping (UITabBarItem, Bool, [ASDisplayNode]) -> Void, itemHasDoubleTapAction: @escaping (UITabBarItem) -> Bool, itemDoubleTapped: @escaping (UITabBarItem) -> Void, contextAction: @escaping (UITabBarItem, ContextExtractedContentContainingView, ContextGesture) -> Void, swipeAction: @escaping (Int, TabBarItemSwipeDirection) -> Void, toolbarActionSelected: @escaping (ToolbarActionOption) -> Void, disabledPressed: @escaping () -> Void, activateSearch: @escaping () -> Void, deactivateSearch: @escaping () -> Void) {
        self.theme = theme
        self.strings = strings
        self.itemSelected = itemSelected
        self.itemHasDoubleTapAction = itemHasDoubleTapAction
        self.itemDoubleTapped = itemDoubleTapped
        self.contextAction = contextAction
        self.disabledOverlayNode = ASDisplayNode()
        self.disabledOverlayNode.backgroundColor = theme.rootController.tabBar.backgroundColor.withAlphaComponent(0.5)
        self.disabledOverlayNode.alpha = 0.0
        self.toolbarActionSelected = toolbarActionSelected
        self.disabledPressed = disabledPressed
        self.activateSearch = activateSearch
        self.deactivateSearch = deactivateSearch

        super.init()
        
        self.setViewBlock({
            return View(frame: CGRect())
        })
        
        (self.view as? View)?.onLayout = { [weak self] in
            guard let self else {
                return
            }
            if self.isUpdateRequested {
                self.isUpdateRequested = false
                if let layoutResult = self.layoutResult {
                    let _ = self.updateImpl(params: layoutResult.params, transition: .immediate)
                }
            }
        }
        
        // MARK: NAGRAM
        (self.view as? View)?.onDidMoveToWindow = { [weak self] in
            guard let self, self.view.window != nil, self.tabBarHidden else {
                return
            }
            self.tabBarEnteredWindowHidden = true
        }
        
        self.backgroundColor = theme.list.plainBackgroundColor
        
        //self.addSubnode(self.tabBarNode)
        //self.addSubnode(self.disabledOverlayNode)
    }
    
    override func didLoad() {
        super.didLoad()
        
        self.disabledOverlayNode.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.disabledTapGesture(_:))))
    }
    
    @objc private func disabledTapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.disabledPressed()
        }
    }
    
    func updateTheme(_ theme: PresentationTheme) {
        self.theme = theme
        self.backgroundColor = theme.list.plainBackgroundColor
        
        self.disabledOverlayNode.backgroundColor = theme.rootController.tabBar.backgroundColor.withAlphaComponent(0.5)
        self.requestUpdate()
    }
    
    func updateIsTabBarEnabled(_ value: Bool, transition: ContainedViewLayoutTransition) {
        transition.updateAlpha(node: self.disabledOverlayNode, alpha: value ? 0.0 : 1.0)
    }
    
    var tabBarHidden = NagramSettings.shared.hideTabBar { // MARK: NAGRAM — 初值读开关
        didSet {
            if self.tabBarHidden != oldValue {
                self.requestUpdate()
            }
        }
    }
    
    /// Where the bar goes in `layout` when it is vertical, nil for the horizontal bar. Every path that lays
    /// out a tab asks this, so they agree on whether the bar's inset applies.
    func sidePlacement(for layout: ContainerViewLayout) -> TabBarSidePlacement? {
        // MARK: NAGRAM — size the vertical bar by the items the bottom-bar settings actually show.
        return tabBarSidePlacement(layout: layout, itemCount: self.nagramSideItemCount(settings: NagramSettings.shared.bottomBarSettings))
    }

    /// The bottom inset the current tab gets, or nil to leave the tab's own.
    func containerLayoutUpdated(_ layout: ContainerViewLayout, toolbar: Toolbar?, transition: ContainedViewLayoutTransition) -> CGFloat? {
        let nagramBottomBarSettings = NagramSettings.shared.bottomBarSettings // MARK: NAGRAM
        let nagramGlassTransparencySettings = currentGlassOverlayTransparencySettings() // MARK: NAGRAM
        let params = Params(layout: layout, toolbar: toolbar, isTabBarHidden: self.tabBarHidden, currentControllerSearchState: self.currentController?.tabBarSearchState, itemCount: self.nagramSideItemCount(settings: nagramBottomBarSettings), nagramBottomBarSettings: nagramBottomBarSettings, nagramGlassTransparencySettings: nagramGlassTransparencySettings, nagramReduceTransparencyEnabled: nagramGlassTransparencySettings.followsSystemTransparency && isReduceTransparencyEnabled()) // MARK: NAGRAM
        if let layoutResult = self.layoutResult, layoutResult.params == params {
            return layoutResult.bottomInset
        } else {
            if case .tablet = params.layout.deviceMetrics.type, self.layoutResult?.params.layout.inputHeight != params.layout.inputHeight {
                keyboardFrameLog("TabBar inputHeight=\(String(describing: params.layout.inputHeight)) width=\(params.layout.size.width)")
            }
            let bottomInset = self.updateImpl(params: params, transition: transition)
            self.layoutResult = LayoutResult(params: params, bottomInset: bottomInset)
            return bottomInset
        }
    }
    
    private func requestUpdate() {
        self.isUpdateRequested = true
        self.view.setNeedsLayout()
    }

    // MARK: NAGRAM — the bar's items as configured: the bottom row and the standalone slot, limited to
    // tabs this controller has. Shared by the layout pass and the side placement so they agree.
    private func nagramVisibleItemIds(settings: NagramBottomBarSettings) -> (bottom: [NagramBottomBarItemId], external: NagramBottomBarItemId?) {
        let availableIds = Set(self.tabBarItems.compactMap { $0.item.nagramBottomBarItemId })
        let bottom = settings.visibleBottomItems(newsTabAvailable: availableIds.contains(.news), callsTabAvailable: availableIds.contains(.calls)).filter { availableIds.contains($0) }
        let external: NagramBottomBarItemId?
        if let externalItemId = settings.externalItem, externalItemId != .search, !settings.hiddenItems.contains(externalItemId), availableIds.contains(externalItemId) {
            external = externalItemId
        } else {
            external = nil
        }
        return (bottom, external)
    }

    // MARK: NAGRAM — the vertical bar has no standalone slot, so it shows the external item in its row.
    private func nagramSideItemCount(settings: NagramBottomBarSettings) -> Int {
        let ids = self.nagramVisibleItemIds(settings: settings)
        return ids.bottom.count + (ids.external == nil ? 0 : 1)
    }

    private func updateImpl(params: Params, transition: ContainedViewLayoutTransition) -> CGFloat? {
        var panelsBottomInset: CGFloat = params.layout.insets(options: []).bottom
        if params.layout.metrics.widthClass == .regular, let inputHeight = params.layout.inputHeight, inputHeight != 0.0 {
            panelsBottomInset = inputHeight + 8.0
        }
        panelsBottomInset = tabBarFloatingBottomInset(bottomInset: panelsBottomInset)

        let sidePlacement = self.sidePlacement(for: params.layout)
        let isCompact = tabBarIsCompact(layout: params.layout, sidePlacement: sidePlacement)
        // Where iOS 27 would switch its tab bar to the wide variant (a vertically compact phone, the bar at least
        // 568pt wide), the bar keeps its own horizontal layout; elsewhere a horizontal bar takes iOS 27's portrait one.
        let isWide = params.layout.size.width > params.layout.size.height && params.layout.size.width >= 568.0
        let isSystemLayout = sidePlacement == nil && !isCompact && !isWide

        var keyboardBottomInset: CGFloat = 0.0
        if let currentController = self.currentController {
            if let tabBarSearchState = currentController.tabBarSearchState, tabBarSearchState.isActive, let inputHeight = params.layout.inputHeight, inputHeight != 0.0 {
                keyboardBottomInset = inputHeight + 8.0
            }
        }

        var sideInset: CGFloat = 12.0
        if max(panelsBottomInset, keyboardBottomInset) <= 28.0 {
            sideInset = 20.0
        }
        
        let bottomBarSettings = params.nagramBottomBarSettings
        // MARK: NAGRAM — callbacks follow their item even when Calls or News moves while a tap is pending.
        let tabBarItemsById = Dictionary(uniqueKeysWithValues: self.tabBarItems.compactMap { item in
            item.item.nagramBottomBarItemId.map { ($0, item.item) }
        })
        let makeComponentItem: (NagramBottomBarItemId) -> TabBarComponent.Item? = { [weak self] id in
            guard let self else {
                return nil
            }
            if id == .search {
                return TabBarComponent.Item(
                    content: .customItem(TabBarComponent.Item.Content.CustomItem(id: AnyHashable("nagram.search"), title: self.strings.Common_Search, icon: .bundleIcon(name: "Navigation/Search"))),
                    action: { [weak self] _ in
                        self?.activateSearch()
                    },
                    doubleTapAction: nil,
                    contextAction: nil
                )
            }
            guard let item = tabBarItemsById[id] else {
                return nil
            }
            return TabBarComponent.Item(
                content: .tabBarItem(item),
                action: { [weak self] isLongTap in
                    self?.itemSelected(item, isLongTap, [])
                },
                doubleTapAction: self.itemHasDoubleTapAction(item) ? { [weak self] in
                    self?.itemDoubleTapped(item)
                } : nil,
                contextAction: { [weak self] gesture, sourceView in
                    self?.contextAction(item, sourceView, gesture)
                }
            )
        }

        let nagramItemIds = self.nagramVisibleItemIds(settings: bottomBarSettings)
        let visibleComponentItems: [TabBarComponent.Item] = nagramItemIds.bottom.compactMap { makeComponentItem($0) }
        let externalComponentItem: TabBarComponent.Item? = nagramItemIds.external.flatMap { makeComponentItem($0) }


        let tabBarBottomInset: CGFloat
        var tabBarSideInset: CGFloat // MARK: NAGRAM
        if isSystemLayout {
            // iOS 27 floats the bar at least 21pt above the bottom edge and from the sides (`minimumPlatterInsets`),
            // and higher by as much as the safe area reaches past the home affordance's 21pt allowance in a 34pt
            // portrait inset.
            tabBarBottomInset = max(max(21.0, params.layout.insets(options: []).bottom - 13.0), keyboardBottomInset)
            tabBarSideInset = 21.0
        } else {
            tabBarBottomInset = max(panelsBottomInset, keyboardBottomInset)
            tabBarSideInset = sideInset
        }

        let previousAppliedPlacement = self.tabBarView.view == nil ? nil : self.appliedPlacement
        let appliedPlacement = TabBarAppliedPlacement(placement: sidePlacement, containerSize: params.layout.size, isHidden: self.tabBarHidden)
        self.appliedPlacement = appliedPlacement
        // Folding or unfolding switches the axis without animation. A rotation that moves the vertical bar
        // fades it from its old place to its new one instead of moving it across the screen.
        var transition = transition
        var tabBarFrameTransition = transition
        var crossfadeDuration: Double?
        switch tabBarPlacementChange(from: previousAppliedPlacement, to: appliedPlacement) {
        case .animate:
            break
        case .immediate:
            transition = .immediate
            tabBarFrameTransition = .immediate
        case .crossfade:
            tabBarFrameTransition = .immediate
            if case let .animated(duration, _) = transition {
                crossfadeDuration = duration
            }
        }

        // MARK: NAGRAM — the vertical bar has no standalone slot; its external item joins the row.
        let componentItems: [TabBarComponent.Item]
        let componentExternalItem: TabBarComponent.Item?
        if sidePlacement != nil {
            componentItems = visibleComponentItems + (externalComponentItem.map { [$0] } ?? [])
            componentExternalItem = nil
        } else {
            componentItems = visibleComponentItems
            componentExternalItem = externalComponentItem
        }

        var selectedId: AnyHashable?
        if self.selectedIndex < self.tabBarItems.count {
            let selectedItem = self.tabBarItems[self.selectedIndex].item
            let isBottomSelected = visibleComponentItems.contains(where: { item in
                if case let .tabBarItem(tabBarItem) = item.content {
                    return tabBarItem === selectedItem
                } else {
                    return false
                }
            })
            let isExternalSelected: Bool
            if let externalComponentItem, case let .tabBarItem(tabBarItem) = externalComponentItem.content {
                isExternalSelected = tabBarItem === selectedItem
            } else {
                isExternalSelected = false
            }
            if isBottomSelected || isExternalSelected {
                selectedId = ObjectIdentifier(selectedItem)
            }
        }
        // MARK: NAGRAM — empty glass containers must not be reused when content returns.
        let tabBarSearchState = self.currentController?.tabBarSearchState
        // The vertical bar lays out no search.
        let searchIsVisible = sidePlacement == nil && bottomBarSettings.isVisible(.search)
        let hasVisibleSearch = searchIsVisible && tabBarSearchState != nil
        let hasTabBarItems = !visibleComponentItems.isEmpty
        let searchMode = bottomBarSettings.effectiveSearchMode(hasVisibleBottomItems: hasTabBarItems) // MARK: NAGRAM
        let hasVisibleTabBarContent = hasTabBarItems || externalComponentItem != nil || hasVisibleSearch
        // MARK: NAGRAM — preserve the default margins unless labeled iPad buttons need the space.
        if isCompact, sidePlacement == nil, UIDevice.current.userInterfaceIdiom == .pad, bottomBarSettings.showLabels {
            tabBarSideInset = nagramTabBarLabeledSideInset(paneWidth: params.layout.size.width, itemCount: visibleComponentItems.count, hasStandaloneSlot: hasVisibleSearch || externalComponentItem != nil, preferredInset: tabBarSideInset)
        }
        if let previousState = self.tabBarContentState {
            if (!previousState.hasItems && hasTabBarItems) || (!previousState.hasContent && hasVisibleTabBarContent) {
                self.needsTabBarRecreation = true
            }
        }
        self.tabBarContentState = (hasTabBarItems, hasVisibleTabBarContent)
        if self.tabBarEnteredWindowHidden && !params.isTabBarHidden {
            self.tabBarEnteredWindowHidden = false
            self.needsTabBarRecreation = true
        }
        if self.needsTabBarRecreation && tabBarSearchState?.isActive != true {
            self.needsTabBarRecreation = false
            let previousTabBarView = self.tabBarView
            self.tabBarView = ComponentView<Empty>()
            previousTabBarView.view?.removeFromSuperview()
        }

        var tabBarTransition = ComponentTransition(transition)
        if self.isChangingSelectedIndex {
            self.isChangingSelectedIndex = false
            tabBarTransition = .spring(duration: 0.4)
        }
        if self.tabBarView.view == nil {
            tabBarTransition = .immediate
        }
        // MARK: NAGRAM — retain the four-slot width until five buttons actually share the row.
        let nagramLayoutItemCount = max(visibleComponentItems.count, 4)
        let tabBarSize = self.tabBarView.update(
            transition: tabBarTransition,
            component: AnyComponent(TabBarComponent(
                theme: self.theme,
                strings: self.strings,
                items: componentItems,
                externalItem: componentExternalItem,
                search: searchIsVisible ? tabBarSearchState.flatMap { tabBarSearchState in
                    return TabBarComponent.Search(
                        isActive: tabBarSearchState.isActive,
                        showsButton: searchMode != .bar,
                        activate: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.activateSearch()
                        },
                        deactivate: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.deactivateSearch()
                        }
                    )
                } : nil,
                selectedId: selectedId,
                outerInsets: UIEdgeInsets(top: 0.0, left: tabBarSideInset, bottom: tabBarBottomInset, right: tabBarSideInset),
                axis: sidePlacement == nil ? .horizontal : .vertical,
                isCompact: isCompact,
                usesSystemLayout: !isWide,
                layoutItemCount: nagramLayoutItemCount,
                isAdaptiveWidth: false,
                alignItemsToLeft: bottomBarSettings.alignment == .spaceBetween,
                centerItemsInAvailableWidth: bottomBarSettings.alignment == .center,
                showItemTitles: bottomBarSettings.showLabels,
                buttonWidthFillRatio: CGFloat(bottomBarSettings.buttonWidthFillRatio) / 100.0
            )),
            environment: {},
            containerSize: sidePlacement?.frame.size ?? CGSize(width: params.layout.size.width - tabBarSideInset * 2.0, height: 100.0)
        )
        // MARK: NAGRAM — use the rendered row, excluding the safe area and temporary toolbar.
        let hasBottomBar = sidePlacement == nil && bottomBarSettings.isBottomBarVisible && hasVisibleTabBarContent
        self.nagramBottomTabBarHeight = hasBottomBar ? tabBarSize.height : nil
        let tabBarFrame: CGRect
        if let sidePlacement {
            tabBarFrame = params.isTabBarHidden ? sidePlacement.hiddenFrame(containerWidth: params.layout.size.width) : sidePlacement.frame
        } else {
            // MARK: NAGRAM — place the horizontal bar by the bottom-bar alignment and width settings.
            let centeredX: CGFloat
            if isSystemLayout {
                // UIKit rounds the centered bar to pixels half away from zero.
                centeredX = floor((params.layout.size.width - tabBarSize.width) * 0.5 * UIScreenScale + 0.5) / UIScreenScale
            } else {
                centeredX = floor((params.layout.size.width - tabBarSize.width) * 0.5)
            }
            let tabBarOriginX: CGFloat
            let onlySearchButton = hasVisibleSearch && searchMode != .bar && !hasTabBarItems && externalComponentItem == nil && tabBarSearchState?.isActive != true
            let fillsAvailableWidth = !onlySearchButton && (bottomBarSettings.buttonWidthFillRatio >= 100 || externalComponentItem != nil || hasVisibleSearch)
            if onlySearchButton {
                tabBarOriginX = params.layout.size.width - tabBarSideInset - tabBarSize.width
            } else if !fillsAvailableWidth && tabBarSearchState?.isActive != true {
                if bottomBarSettings.alignment == .spaceBetween { // MARK: NAGRAM
                    tabBarOriginX = tabBarSideInset
                } else {
                    tabBarOriginX = centeredX
                }
            } else {
                tabBarOriginX = centeredX
            }
            tabBarFrame = CGRect(origin: CGPoint(x: tabBarOriginX, y: params.layout.size.height - (params.isTabBarHidden ? 0.0 : (tabBarSize.height + tabBarBottomInset))), size: tabBarSize)
        }
        
        if let tabBarComponentView = self.tabBarView.view {
            // MARK: NAGRAM — attach restored glass at its final size and opacity.
            let isNewlyAttached = tabBarComponentView.superview == nil
            let viewFrameTransition: ContainedViewLayoutTransition
            let viewAlphaTransition: ContainedViewLayoutTransition
            if isNewlyAttached {
                viewFrameTransition = .immediate
                viewAlphaTransition = .immediate
                tabBarComponentView.frame = tabBarFrame
                self.view.addSubview(tabBarComponentView)
            } else {
                viewFrameTransition = tabBarFrameTransition
                viewAlphaTransition = transition
            }
            // MARK: NAGRAM — hidden or empty bars are transparent and do not take touches.
            let tabBarAlpha: CGFloat = !params.isTabBarHidden && params.toolbar == nil && hasVisibleTabBarContent ? 1.0 : 0.0
            if !isNewlyAttached, let crossfadeDuration, let previousAppliedPlacement, let previousPlacement = previousAppliedPlacement.placement {
                if !previousAppliedPlacement.isHidden && tabBarComponentView.alpha > 0.0, let snapshotView = tabBarComponentView.snapshotView(afterScreenUpdates: false) {
                    snapshotView.frame = previousPlacement.movedFrame(from: previousAppliedPlacement.containerSize, to: params.layout.size)
                    self.view.insertSubview(snapshotView, aboveSubview: tabBarComponentView)
                    snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: crossfadeDuration * 0.5, removeOnCompletion: false, completion: { [weak snapshotView] _ in
                        snapshotView?.removeFromSuperview()
                    })
                }
                if !self.tabBarHidden && tabBarAlpha > 0.0 {
                    tabBarComponentView.layer.animateAlpha(from: 0.0, to: tabBarAlpha, duration: crossfadeDuration * 0.5, delay: crossfadeDuration * 0.5)
                }
            }
            viewFrameTransition.updateFrame(view: tabBarComponentView, frame: tabBarFrame)
            viewAlphaTransition.updateAlpha(layer: tabBarComponentView.layer, alpha: tabBarAlpha)
            tabBarComponentView.isUserInteractionEnabled = tabBarAlpha > 0.0
            // A hidden bar is moved below the screen, not removed: VoiceOver must not reach it there.
            tabBarComponentView.accessibilityElementsHidden = self.tabBarHidden
        }
        
        tabBarFrameTransition.updateFrame(node: self.disabledOverlayNode, frame: tabBarFrame)
        
        let toolbarHeight = 44.0
        let toolbarFrame: CGRect
        if sidePlacement != nil {
            toolbarFrame = tabBarSideToolbarFrame(layout: params.layout, sideMargin: sideInset, bottomInset: panelsBottomInset, height: toolbarHeight)
        } else {
            toolbarFrame = CGRect(origin: CGPoint(x: sideInset, y: params.layout.size.height - panelsBottomInset - toolbarHeight), size: CGSize(width: params.layout.size.width - sideInset * 2.0, height: toolbarHeight))
        }
        
        if let toolbarData = params.toolbar {
            let toolbar: ComponentView<Empty>
            var toolbarTransition = ComponentTransition(transition)
            if let current = self.toolbar {
                toolbar = current
            } else {
                toolbar = ComponentView()
                self.toolbar = toolbar
                toolbarTransition = .immediate
            }
            
            let _ = toolbar.update(
                transition: toolbarTransition,
                component: AnyComponent(GlassControlPanelComponent(
                    theme: self.theme,
                    leftItem: toolbarData.leftAction.flatMap { value in
                        return GlassControlPanelComponent.Item(
                            items: [GlassControlGroupComponent.Item(
                                id: "left_" + value.title,
                                content: .text(value.title),
                                foregroundColor: value.customTitleColor,
                                action: value.isEnabled ? { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    self.toolbarActionSelected(.left)
                                } : nil
                            )],
                            background: .panel
                        )
                    },
                    centralItem: toolbarData.middleAction.flatMap { value in
                        return GlassControlPanelComponent.Item(
                            items: [GlassControlGroupComponent.Item(
                                id: "right_" + value.title,
                                content: .text(value.title),
                                foregroundColor: value.customTitleColor,
                                action: value.isEnabled ? { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    self.toolbarActionSelected(.middle)
                                } : nil
                            )],
                            background: .panel
                        )
                    },
                    rightItem: toolbarData.rightAction.flatMap { value in
                        return GlassControlPanelComponent.Item(
                            items: [GlassControlGroupComponent.Item(
                                id: "right_" + value.title,
                                content: .text(value.title),
                                foregroundColor: value.customTitleColor,
                                action: value.isEnabled ? { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    self.toolbarActionSelected(.right)
                                } : nil
                            )],
                            background: .panel
                        )
                    },
                    centerAlignmentIfPossible: true
                )),
                environment: {},
                containerSize: toolbarFrame.size
            )
            
            if let toolbarView = toolbar.view {
                if toolbarView.superview == nil {
                    self.view.addSubview(toolbarView)
                    toolbarView.alpha = 0.0
                }
                toolbarTransition.setFrame(view: toolbarView, frame: toolbarFrame)
                ComponentTransition(transition).setAlpha(view: toolbarView, alpha: 1.0)
            }
        } else if let toolbar = self.toolbar {
            self.toolbar = nil
            if let toolbarView = toolbar.view {
                ComponentTransition(transition).setAlpha(view: toolbarView, alpha: 0.0, completion: { [weak toolbarView] _ in
                    toolbarView?.removeFromSuperview()
                })
            }
        }
        
        if sidePlacement != nil {
            // The content already keeps clear of the strip through the side safe inset; only the edit
            // toolbar at the bottom needs an inset.
            return params.toolbar != nil ? panelsBottomInset + toolbarHeight : nil
        }
        // MARK: NAGRAM — a bar with nothing visible takes no inset.
        if params.toolbar == nil && !hasVisibleTabBarContent {
            return 0.0
        }
        return params.layout.size.height - tabBarFrame.minY
    }
    
    func frameForControllerTab(at index: Int) -> CGRect? {
        guard let tabBarView = self.tabBarView.view as? TabBarComponent.View else {
            return nil
        }
        guard self.tabBarItems.indices.contains(index) else {
            return nil
        }
        let itemId = AnyHashable(ObjectIdentifier(self.tabBarItems[index].item))
        guard let itemFrame = tabBarView.frameForItem(id: itemId) else {
            return nil
        }
        return self.view.convert(itemFrame, from: tabBarView)
    }
    
    func isPointInsideContentArea(point: CGPoint) -> Bool {
        guard let tabBarView = self.tabBarView.view else {
            return false
        }
        if let sidePlacement = self.appliedPlacement?.placement {
            switch sidePlacement.edge {
            case .left:
                return point.x > tabBarView.frame.maxX
            case .right:
                return point.x < tabBarView.frame.minX
            }
        }
        if point.y < tabBarView.frame.minY {
            return true
        }
        return false
    }
    
    func updateTabBarItems(items: [TabBarNodeItem]) {
        self.tabBarItems = items
        self.requestUpdate()
    }
    
    func updateSelectedIndex(index: Int) {
        self.selectedIndex = index
        self.isChangingSelectedIndex = true
        self.requestUpdate()
    }
}
