import SwiftUI

/// All six vertical feeds stay mounted. Pan events only update the translation
/// node; they never change the feed's identity or its committed sort.
@MainActor
struct HomePagingSurface<Content: View>: View {
    @Binding var selection: FeedKind
    let motion: HomeSwipeMotion
    @GestureState private var legacyDragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewBuilder let draw: (FeedKind, CGSize) -> Content
    private let sorts = FeedKind.allCases
    private var selectedIndex: Int { sorts.firstIndex(of: selection) ?? 0 }

    var body: some View {
        GeometryReader { viewport in
            let size = viewport.size
            if size.width > 0, size.height > 0 {
                gestures(
                    Color.clear.overlay(alignment: .topLeading) {
                        HomeTranslatedTrack(motion: motion, initial: CGFloat(selectedIndex), width: size.width) {
                            HStack(spacing: 0) {
                                ForEach(sorts, id: \.self) { sort in
                                    draw(sort, size)
                                        .frame(width: size.width, height: size.height)
                                        .accessibilityHidden(sort != selection)
                                        .allowsHitTesting(sort == selection)
                                }
                            }
                            .frame(width: size.width * CGFloat(sorts.count), height: size.height)
                        }
                    }
                    .contentShape(Rectangle()),
                    width: size.width
                )
            }
        }
        .onAppear { motion.reset(to: selectedIndex) }
        .onDisappear { motion.reset(to: selectedIndex) }
        .onChange(of: selection) { _, _ in motion.finish(at: selectedIndex, immediately: reduceMotion) }
        #if DEBUG && targetEnvironment(simulator)
        .overlay(alignment: .bottomLeading) {
            if PresentationFixture.exercisesHomeMotion {
                HomeMotionReadout(motion: motion)
            }
        }
        #endif
    }

    @ViewBuilder private func gestures<V: View>(_ content: V, width: CGFloat) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(HomeGridPan(slide: { update($0, width: width) },
                                        finish: { finish($0, prediction: $1, width: width) },
                                        cancel: snapBack))
        } else {
            content.simultaneousGesture(DragGesture(minimumDistance: 18, coordinateSpace: .global)
                .updating($legacyDragging) { _, active, _ in active = true }
                .onChanged { value in
                    let d = value.translation
                    if motion.isTracking || abs(d.width) > abs(d.height) * 1.65 {
                        update(d.width, width: width)
                    }
                }
                .onEnded { value in
                    guard motion.isTracking else { return }
                    finish(value.translation.width, prediction: value.predictedEndTranslation.width, width: width)
                })
                .onChange(of: legacyDragging) { _, active in
                    // A system gesture can cancel without delivering onEnded.
                    if !active { DispatchQueue.main.async { if !legacyDragging { snapBack() } } }
                }
        }
    }

    private func update(_ travel: CGFloat, width: CGFloat) {
        guard width > 0 else { return }
        let start = motion.beginIfNeeded(at: selectedIndex)
        guard !reduceMotion else { return }
        let lower = CGFloat(max(0, start.index - 1))
        let upper = CGFloat(min(sorts.count - 1, start.index + 1))
        let raw = start.position - travel / width
        let limit = min(upper, max(lower, raw))
        motion.follow(limit + (raw - limit) * 0.12)
    }

    private func finish(_ travel: CGFloat, prediction: CGFloat, width: CGFloat) {
        guard let index = motion.dragIndex else { return }
        var target = index
        if abs(travel) >= max(36, width * 0.22) ||
            (abs(travel) >= 24 && travel * prediction > 0 && abs(prediction) >= width * 0.34) {
            target = min(sorts.count - 1, max(0, index + (travel < 0 ? 1 : -1)))
        }
        let committed = sorts[target]
        // Do not start a cold load or change hit testing until the page settles.
        motion.finish(at: target, immediately: reduceMotion) { selection = committed }
    }

    private func snapBack() {
        guard let index = motion.dragIndex else { return }
        motion.finish(at: index, immediately: reduceMotion) { selection = sorts[index] }
    }
}

@MainActor
private struct HomeTranslatedTrack<Content: View>: View {
    let motion: HomeSwipeMotion
    let initial: CGFloat
    let width: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        let shifted = content.offset(x: -(motion.position ?? initial) * width)
        #if DEBUG && targetEnvironment(simulator)
        if PresentationFixture.exercisesHomeMotion {
            // Measure the laid-out track's actual X, not the input translation.
            content
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: {
                    motion.observeTrack(globalX: $0, width: width)
                }
                .offset(x: -(motion.position ?? initial) * width)
        } else { shifted }
        #else
        shifted
        #endif
    }
}

#if DEBUG && targetEnvironment(simulator)
@MainActor
private struct HomeMotionReadout: View {
    let motion: HomeSwipeMotion
    var body: some View {
        Text(motion.proofSummary).font(.system(size: 8)).lineLimit(1)
            .padding(2).background(.regularMaterial)
            .accessibilityIdentifier("home.motionProof")
            .allowsHitTesting(false)
    }
}
#endif
