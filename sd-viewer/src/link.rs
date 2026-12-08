/// The ticket in the portal's Connect link, `systemdesk://connect?session_token=…`. It is all that is taken from the
/// link: which portal to open is built into the program, so a link cannot point this window anywhere else.
pub fn ticket(link: &str) -> Option<&str> {
    let rest = link.strip_prefix("systemdesk://connect")?;
    let query = rest.strip_prefix('?').or_else(|| rest.strip_prefix("/?"))?;
    let ticket = query.split('&').find_map(|part| part.strip_prefix("session_token="))?;
    let plain = ticket.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_');
    (plain && (20..=100).contains(&ticket.len())).then_some(ticket)
}

#[cfg(test)]
mod tests {
    use super::ticket;

    const GOOD: &str = "abcDEF123-_abcDEF123-_abcDEF123-_";

    #[test]
    fn takes_the_ticket_of_a_connect_link() {
        assert_eq!(ticket(&format!("systemdesk://connect?session_token={GOOD}")), Some(GOOD));
        assert_eq!(ticket(&format!("systemdesk://connect/?session_token={GOOD}")), Some(GOOD));
        assert_eq!(ticket(&format!("systemdesk://connect?x=1&session_token={GOOD}&y=2")), Some(GOOD));
    }

    #[test]
    fn refuses_everything_else() {
        for link in [
            "",
            "systemdesk://connect",
            "systemdesk://connect/123456789",
            "systemdesk://connectx?session_token=abcDEF123abcDEF123abcDEF123",
            "https://connect?session_token=abcDEF123abcDEF123abcDEF123",
            "systemdesk://connect?session_token=short",
            "systemdesk://connect?session_token=abcDEF123abcDEF123abcDEF123/../x",
            "systemdesk://connect?session_token=abcDEF123abcDEF123#abcDEF123",
            "systemdesk://connect?token=abcDEF123abcDEF123abcDEF123",
        ] {
            assert_eq!(ticket(link), None, "{link}");
        }
        assert_eq!(ticket(&format!("systemdesk://connect?session_token={}", "a".repeat(101))), None);
    }
}
