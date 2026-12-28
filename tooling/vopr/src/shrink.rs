//! Delta-debugging (`ddmin`) minimal counterexample trace shrinker.

/// Shrinks `trace` using standard `ddmin` while `fails(&candidate)` remains `true`.
pub fn ddmin_shrink<T: Clone>(trace: &[T], mut fails: impl FnMut(&[T]) -> bool) -> Vec<T> {
    let mut current = trace.to_vec();
    let mut n = 2usize;
    while current.len() >= 2 {
        let chunk = current.len().div_ceil(n);
        let mut reduced = false;
        for start in (0..current.len()).step_by(chunk) {
            let end = (start + chunk).min(current.len());
            let mut candidate = Vec::with_capacity(current.len() - (end - start));
            candidate.extend_from_slice(&current[..start]);
            candidate.extend_from_slice(&current[end..]);
            if !candidate.is_empty() && fails(&candidate) {
                current = candidate;
                n = n.saturating_sub(1).max(2);
                reduced = true;
                break;
            }
        }
        if !reduced {
            if n >= current.len() {
                break;
            }
            n = (n * 2).min(current.len());
        }
    }
    current
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ddmin_shrinks_to_minimal_failing_subtrace() {
        let trace = vec![1, 2, 3, 4, 5, 6];
        let shrunk = ddmin_shrink(&trace, |sub| sub.contains(&2) && sub.contains(&5));
        assert_eq!(shrunk, vec![2, 5]);
    }
}
