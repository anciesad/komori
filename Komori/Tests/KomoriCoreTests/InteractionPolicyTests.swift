import Testing
import KomoriCore

@Test func shelfRetentionHonorsPinAndExactExpiry() {
  #expect(InteractionPolicy.keep(pinned: true, age: 4000, lifetime: 3600))
  #expect(!InteractionPolicy.keep(pinned: false, age: 3600, lifetime: 3600))
  #expect(InteractionPolicy.keep(pinned: false, age: 3599, lifetime: 3600))
}
@Test func presentationPrivacyIsOptIn() {
  #expect(InteractionPolicy.privatePanel(manual: true, automatic: false, mirrored: false))
  #expect(!InteractionPolicy.privatePanel(manual: false, automatic: false, mirrored: true))
  #expect(InteractionPolicy.privatePanel(manual: false, automatic: true, mirrored: true))
  #expect(!InteractionPolicy.privatePanel(manual: false, automatic: true, mirrored: false))
}
@Test func intentionalHoverOrPassingPointer() {
  #expect(InteractionPolicy.passingAcross(dx: -24, dy: 2, milliseconds: 20))
  #expect(!InteractionPolicy.passingAcross(dx: -24, dy: 40, milliseconds: 20))
  #expect(!InteractionPolicy.passingAcross(dx: 1, dy: 0, milliseconds: 20))
}
@Test func compactVolumeLimitsSingleJump() {
  #expect(InteractionPolicy.volumeStep(delta: 90, precise: true) == 0.0625)
  #expect(InteractionPolicy.volumeStep(delta: -4, precise: false) == -0.0625)
  #expect(InteractionPolicy.volumeStep(delta: 0, precise: true) == 0)
}

import Foundation

@Test func shelfDeletionRequiresAnUnreferencedDirectChild() {
  let folder = URL(fileURLWithPath: "/tmp/Shelf", isDirectory: true)
  let copy = folder.appendingPathComponent("copy.png")
  #expect(ShelfStorage.canDiscard(copy, in: folder, referenced: []))
  #expect(!ShelfStorage.canDiscard(copy, in: folder, referenced: [copy.path]))
  for path in ["../Shelf Originals/photo.png", "../original.png", "nested/a", "shelf.json"] {
    #expect(!ShelfStorage.canDiscard(folder.appendingPathComponent(path), in: folder, referenced: []))
  }
}

@Test func coverSwipeNeverTurnsIntoVolume() {
  var gesture = CoverScroll()
  #expect(gesture.add(dx: 0, dy: 2) == 0)
  #expect(gesture.add(dx: 9, dy: 1) == 0)
  #expect(gesture.add(dx: 0, dy: 30) == 0)
  #expect(gesture.axis == .horizontal)
}
@Test func deliberateVolumeScrollAccumulatesSmallDeltas() {
  var gesture = CoverScroll()
  #expect(gesture.add(dx: 1, dy: -3) == 0)
  #expect(gesture.add(dx: 1, dy: -3) == -6)
  #expect(gesture.add(dx: 7, dy: 1) == 1)
}
