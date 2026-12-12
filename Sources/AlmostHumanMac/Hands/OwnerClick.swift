/// Whether a press on a Yes button was the owner's own mouse. Almost Human can post clicks too, and hers never count.
public enum OwnerClick {
    /// `sourcePID`: which process made the event (0 for the real mouse). nil: no event at all, as when a script presses it.
    public static func isOwners(isMouseUp: Bool, sourcePID: Int64?, ownPID: Int64) -> Bool {
        guard isMouseUp, let sourcePID else { return false }
        return sourcePID != ownPID
    }
}
