//! Made-up messages, for the lists step 1 of the rewrite tries out. Gone with the first real screen.

pub struct Message {
    pub id: u32,
    pub author: String,
    pub text: String,
    /// The first of several by one author, which gets the name above it.
    pub starts_group: bool,
}

/// `count` messages before the one with id `before`, oldest first. There are ten thousand.
pub fn page(before: u32, count: u32) -> Vec<Message> {
    const WORDS: [&str; 8] = ["rain", "on the", "window", "again", "tonight", "and", "nobody", "minds"];
    (before.saturating_sub(count)..before)
        .map(|id| Message {
            id,
            author: ["Ana", "Bogdan", "Călin"][(id as usize / 4) % 3].into(),
            text: {
                let words = (id * 7919 % 97) as usize / (1 + (id % 3) as usize) + 1;
                let text: Vec<_> = (0..words).map(|word| WORDS[(id as usize + word * 3) % 8]).collect();
                format!("{id}: {}", text.join(" "))
            },
            starts_group: id.is_multiple_of(4),
        })
        .collect()
}
