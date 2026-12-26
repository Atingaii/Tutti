//! Reassembles access units from RTP: H.264 per RFC 6184 (single NAL, STAP-A, FU-A) and HEVC
//! per RFC 7798 (single NAL, AP, FU), in non-interleaved mode.
//!
//! An access unit ends at the RTP marker bit, or at a new timestamp if a marker went missing.
//! The tunnel delivers datagrams in order, so a sequence gap is a loss: the access unit it
//! touches is dropped whole rather than handed to a decoder that would render the hole.

use crate::params::Codec;

const MAX_ACCESS_UNIT_BYTES: usize = 16 * 1024 * 1024;
const MAX_ACCESS_UNIT_NALS: usize = 4096;

/// The fixed footer the display service appends to each coded-slice NAL unit, which Apple's own
/// receiver strips before decoding (as observed by pymobiledevice3).
const DISPLAY_SERVICE_TRAILER: [u8; 14] = [
    0x04, 0xF0, 0x0A, 0xC0, 0x00, 0x00, 0x03, 0x00, 0x00, 0x04, 0xEC, 0x0A, 0xB0, 0x03,
];

#[derive(Debug, PartialEq, Eq)]
pub struct AccessUnit {
    pub nals: Vec<Vec<u8>>,
    pub timestamp: u32,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Assembled {
    Unit(AccessUnit),
    /// An access unit was lost or arrived incomplete.
    Lost,
}

pub struct Depacketizer {
    codec: Codec,
    next_seq: Option<u16>,
    current: Option<Assembly>,
}

struct Assembly {
    timestamp: u32,
    /// After reporting a loss, ignore the rest of the access unit.
    pending: Option<PendingUnit>,
}

struct PendingUnit {
    codec: Codec,
    payload_bytes: usize,
    nals: Vec<Vec<u8>>,
    fragment: Option<Vec<u8>>,
}

/// True if `a` comes before `b` in RTP sequence order (RFC 1982 serial arithmetic).
fn seq_before(a: u16, b: u16) -> bool {
    let diff = b.wrapping_sub(a);
    diff != 0 && diff < 0x8000
}

impl Depacketizer {
    pub fn new(codec: Codec) -> Self {
        Self {
            codec,
            next_seq: None,
            current: None,
        }
    }

    pub fn codec(&self) -> Codec {
        self.codec
    }

    /// Feeds one RTP packet. A timestamp change can finish one unit before the packet is handled.
    pub fn push(
        &mut self,
        seq: u16,
        timestamp: u32,
        marker: bool,
        payload: &[u8],
    ) -> Vec<Assembled> {
        let mut out = Vec::new();
        let gap = if let Some(next) = self.next_seq {
            if seq_before(seq, next) {
                return out;
            }
            seq != next
        } else {
            false
        };
        self.next_seq = Some(seq.wrapping_add(1));

        if self
            .current
            .as_ref()
            .is_some_and(|unit| unit.timestamp != timestamp)
        {
            out.extend(self.current.take().and_then(|unit| unit.finish(gap)));
        }

        let current = self.current.get_or_insert_with(|| Assembly {
            timestamp,
            pending: Some(PendingUnit {
                codec: self.codec,
                payload_bytes: 0,
                nals: Vec::new(),
                fragment: None,
            }),
        });
        // A gap on a timestamp change can have taken part of both access units.
        if let Some(unit) = current.pending.as_mut()
            && (gap || unit.push(payload).is_err())
        {
            current.pending = None;
            out.push(Assembled::Lost);
        }

        if marker {
            out.extend(self.current.take().and_then(|unit| unit.finish(false)));
        }
        out
    }
}

impl Assembly {
    fn finish(self, gap: bool) -> Option<Assembled> {
        let PendingUnit { nals, fragment, .. } = self.pending?;
        if gap || fragment.is_some() {
            Some(Assembled::Lost)
        } else if nals.is_empty() {
            None
        } else {
            Some(Assembled::Unit(AccessUnit {
                nals,
                timestamp: self.timestamp,
            }))
        }
    }
}

impl PendingUnit {
    fn push(&mut self, payload: &[u8]) -> Result<(), ()> {
        // Counting payload bytes also covers open fragments and their reconstructed NAL headers.
        if payload.len() > MAX_ACCESS_UNIT_BYTES - self.payload_bytes {
            return Err(());
        }
        self.payload_bytes += payload.len();
        match self.codec {
            Codec::H264 => self.push_h264(payload),
            Codec::Hevc => self.push_hevc(payload),
        }
    }

    fn emit(&mut self, nal: impl Into<Vec<u8>>) -> Result<(), ()> {
        let mut nal = nal.into();
        if self.codec == Codec::Hevc
            && nal.first().is_some_and(|header| (header >> 1) & 0x3F <= 31)
            && nal.ends_with(&DISPLAY_SERVICE_TRAILER)
        {
            nal.truncate(nal.len() - DISPLAY_SERVICE_TRAILER.len());
        }
        if !nal.is_empty() {
            if self.nals.len() == MAX_ACCESS_UNIT_NALS {
                return Err(());
            }
            self.nals.push(nal);
        }
        Ok(())
    }

    /// A whole NAL or a new fragment means the previous fragment's end was lost.
    fn require_no_fragment(&self) -> Result<(), ()> {
        self.fragment.is_none().then_some(()).ok_or(())
    }

    fn aggregation(&mut self, payload: &[u8], header_len: usize) -> Result<(), ()> {
        let mut offset = header_len;
        while offset + 2 <= payload.len() {
            let size = u16::from_be_bytes([payload[offset], payload[offset + 1]]) as usize;
            offset += 2;
            let nal = payload.get(offset..offset + size).ok_or(())?;
            self.emit(nal)?;
            offset += size;
        }
        Ok(())
    }

    fn fragment_piece(
        &mut self,
        start: bool,
        end: bool,
        header: &[u8],
        piece: &[u8],
    ) -> Result<(), ()> {
        if start {
            self.require_no_fragment()?;
            self.fragment = Some(header.to_vec());
        }
        self.fragment.as_mut().ok_or(())?.extend_from_slice(piece);
        if end && let Some(nal) = self.fragment.take() {
            self.emit(nal)?;
        }
        Ok(())
    }

    fn push_h264(&mut self, payload: &[u8]) -> Result<(), ()> {
        let Some(&indicator) = payload.first() else {
            return Ok(());
        };
        match indicator & 0x1F {
            1..=23 => {
                self.require_no_fragment()?;
                self.emit(payload)
            }
            24 => {
                self.require_no_fragment()?;
                self.aggregation(payload, 1)
            }
            28 => {
                let &header = payload.get(1).ok_or(())?;
                let nal_header = [(indicator & 0xE0) | (header & 0x1F)];
                self.fragment_piece(
                    header & 0x80 != 0,
                    header & 0x40 != 0,
                    &nal_header,
                    &payload[2..],
                )
            }
            _ => Err(()),
        }
    }

    fn push_hevc(&mut self, payload: &[u8]) -> Result<(), ()> {
        if payload.len() < 2 {
            return Ok(());
        }
        match (payload[0] >> 1) & 0x3F {
            48 => {
                self.require_no_fragment()?;
                self.aggregation(payload, 2)
            }
            49 => {
                let &header = payload.get(2).ok_or(())?;
                let nal_header = [(payload[0] & 0x81) | ((header & 0x3F) << 1), payload[1]];
                self.fragment_piece(
                    header & 0x80 != 0,
                    header & 0x40 != 0,
                    &nal_header,
                    &payload[3..],
                )
            }
            50..=63 => Err(()),
            _ => {
                self.require_no_fragment()?;
                self.emit(payload)
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn unit(nals: &[&[u8]], timestamp: u32) -> Assembled {
        Assembled::Unit(AccessUnit {
            nals: nals.iter().map(|nal| nal.to_vec()).collect(),
            timestamp,
        })
    }

    #[test]
    fn joins_h264_fragments_and_aggregates() {
        let mut d = Depacketizer::new(Codec::H264);
        assert!(
            d.push(1, 10, false, &[0x18, 0, 2, 0x67, 1, 0, 1, 0x68])
                .is_empty()
        );
        assert!(d.push(2, 10, false, &[0x7C, 0x85, 0xAA]).is_empty());
        assert!(d.push(3, 10, false, &[0x7C, 0x05, 0xBB]).is_empty());
        assert_eq!(
            d.push(4, 10, true, &[0x7C, 0x45, 0xCC]),
            vec![unit(&[&[0x67, 1], &[0x68], &[0x65, 0xAA, 0xBB, 0xCC]], 10)]
        );
    }

    #[test]
    fn joins_hevc_fragments_and_strips_the_trailer() {
        let mut d = Depacketizer::new(Codec::Hevc);
        assert!(d.push(7, 5, false, &[0x62, 0x01, 0x93, 0xAA]).is_empty());
        let mut last = vec![0x62, 0x01, 0x53, 0xBB];
        last.extend_from_slice(&DISPLAY_SERVICE_TRAILER);
        assert_eq!(
            d.push(8, 5, true, &last),
            vec![unit(&[&[0x26, 0x01, 0xAA, 0xBB]], 5)]
        );
    }

    #[test]
    fn drops_an_access_unit_with_a_gap() {
        let mut d = Depacketizer::new(Codec::H264);
        assert!(d.push(1, 10, false, &[0x7C, 0x85, 0xAA]).is_empty());
        assert_eq!(
            d.push(3, 10, true, &[0x7C, 0x45, 0xCC]),
            vec![Assembled::Lost]
        );
        assert_eq!(
            d.push(4, 20, true, &[0x41, 0x9A]),
            vec![unit(&[&[0x41, 0x9A]], 20)]
        );
    }

    #[test]
    fn closes_an_access_unit_on_a_new_timestamp() {
        let mut d = Depacketizer::new(Codec::H264);
        assert!(d.push(65535, 10, false, &[0x41, 1]).is_empty());
        assert_eq!(
            d.push(0, 20, true, &[0x41, 2]),
            vec![unit(&[&[0x41, 1]], 10), unit(&[&[0x41, 2]], 20)]
        );
        assert!(d.push(65535, 30, true, &[0x41, 3]).is_empty());
    }
}
