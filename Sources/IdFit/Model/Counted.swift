extension Int {
    /// This many of something, in words: "1 page", "3 pages".
    func counted(_ noun: String) -> String {
        self == 1 ? "1 \(noun)" : "\(self) \(noun)s"
    }
}
