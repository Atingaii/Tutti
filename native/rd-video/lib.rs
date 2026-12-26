#![cfg_attr(all(target_arch = "wasm32", not(test)), no_std)]

// Each descriptor holds the six big-endian header words in native order.
// Return zero for any partial or invalid packet so the stream decoder sees the
// original chunk intact, including any good packets preceding the bad header.
const HEADER: usize = 24;
type Descriptor = [u32; HEADER / 4];

fn decode(mut bytes: &[u8], output: &mut [Descriptor]) -> usize {
    let mut count = 0;
    while let Some((header, body)) = bytes.split_first_chunk::<HEADER>() {
        let Some(slot) = output.get_mut(count) else {
            return 0;
        };
        if header[0] != 1
            || !matches!(header[1], 1 | 2 | 3 | 0x10)
            || header[2] > 15
            || header[8] != 0
            || header[9] > 0x1f
        {
            return 0;
        }
        for (word, bytes) in slot.iter_mut().zip(header.as_chunks::<4>().0) {
            *word = u32::from_be_bytes(*bytes);
        }
        let Some(rest) = body.get(slot[5] as usize..) else {
            return 0;
        };
        bytes = rest;
        count += 1;
    }
    if bytes.is_empty() { count } else { 0 }
}

#[cfg(all(target_arch = "wasm32", not(test)))]
mod wasm {
    use super::*;

    // Staging larger chunks costs more than reading the headers in JavaScript.
    const CAPACITY: usize = 1024;
    static mut INPUT: [u8; CAPACITY] = [0; CAPACITY];
    static mut OUTPUT: [Descriptor; CAPACITY / HEADER] = [[0; 6]; CAPACITY / HEADER];

    #[unsafe(no_mangle)]
    pub extern "C" fn capacity() -> usize {
        CAPACITY
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn input() -> *mut u8 {
        (&raw mut INPUT).cast()
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn output() -> *mut Descriptor {
        (&raw mut OUTPUT).cast()
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn scan(length: usize) -> usize {
        if length > CAPACITY {
            return 0;
        }
        // One synchronous caller, unshared memory and no imports. JavaScript
        // writes INPUT before this call and reads OUTPUT only after it returns.
        unsafe {
            decode(
                core::slice::from_raw_parts(input(), length),
                core::slice::from_raw_parts_mut(output(), CAPACITY / HEADER),
            )
        }
    }

    #[panic_handler]
    fn panic(_: &core::panic::PanicInfo) -> ! {
        core::arch::wasm32::unreachable()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const FRAME: [u8; 27] = [
        1, 2, 15, 0xff, 0xfe, 0xdc, 0xba, 0x98, 0, 0x1f, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x07,
        0x80, 0x04, 0x38, 0, 0, 0, 3, 0x65, 0x88, 0x84,
    ];

    #[test]
    fn unaligned_headers_and_empty_payloads() {
        let mut frames = Vec::new();
        for kind in [1, 2, 3, 16] {
            let mut frame = FRAME;
            frame[1] = kind;
            frames.extend(frame);
        }
        let mut empty = FRAME[..HEADER].to_vec();
        empty[23] = 0;
        frames.extend(empty);
        let mut out = [[0; 6]; 5];
        assert_eq!(decode(&frames, &mut out), 5);
        assert_eq!(
            out[1],
            [0x01020fff, 0xfedcba98, 0x1fffff, 0xffffffff, 0x07800438, 3]
        );
        assert_eq!(out[3][0], 0x01100fff);
        assert_eq!(out[4][5], 0);
    }

    #[test]
    fn invalid_or_truncated_batch_falls_back_as_a_whole() {
        let mut out = [[0; 6]; 2];
        let frames = FRAME.repeat(2);
        for n in 1..FRAME.len() {
            assert_eq!(decode(&frames[..FRAME.len() + n], &mut out), 0);
        }
        for (index, value) in [(0, 2), (1, 4), (2, 16), (8, 1), (9, 32), (20, 255), (23, 4)] {
            let mut malformed = frames.clone();
            malformed[FRAME.len() + index] = value;
            assert_eq!(decode(&malformed, &mut out), 0);
        }
        assert_eq!(decode(&frames, &mut out[..1]), 0);
    }
}
