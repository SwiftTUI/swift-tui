/// The rows of the previous raster surface that the rasterizer must paint
/// again. It copies the other rows.
///
/// The frame tail makes the hint from a difference of two draw trees, before
/// the raster stage runs. The hint can name a row whose cells do not change.
/// It must not omit a row whose cells do change, because the rasterizer cannot
/// see the omission. No hint means that nothing is known, and the rasterizer
/// paints every row.
///
/// A hint names whole rows only. The rasterizer clears a damaged row in full
/// before it paints, so a range of columns would not narrow its work.
///
/// This is not ``ArtifactDamage``, which says what the raster stage changed,
/// and not ``HostDamage``, which says what a host must show.
package struct RasterReuseHint: Equatable, Sendable {
  package var dirtyRows: Set<Int>

  package init(dirtyRows: Set<Int>) {
    self.dirtyRows = dirtyRows
  }
}
