import Foundation

/// Argon2id key derivation (RFC 9106, version 0x13).
/// A memory-hard password hash. Voce uses it to turn a spoken passphrase
/// into a 256-bit key. It is a key derivation function, not a cipher;
/// all encryption in Voce is done with Apple CryptoKit.
enum Argon2id {
    struct Parameters {
        var iterations: Int
        var memoryKiB: Int
        var parallelism: Int
        var tagLength: Int

        /// Parameters for spoken keys: 64 MiB, 3 passes. Takes well under a second on a recent iPhone.
        static let spokenKey = Parameters(iterations: 3, memoryKiB: 64 * 1024, parallelism: 1, tagLength: 32)
        /// Parameters for backup files.
        static let backup = Parameters(iterations: 3, memoryKiB: 64 * 1024, parallelism: 1, tagLength: 32)
    }

    private static let blockWords = 128
    private static let syncPoints = 4
    private static let version: UInt32 = 0x13
    private static let typeID: UInt32 = 2

    static func hash(password: [UInt8], salt: [UInt8], secret: [UInt8] = [], associatedData: [UInt8] = [], parameters p: Parameters) -> [UInt8] {
        let lanes = p.parallelism
        var memoryBlocks = max(p.memoryKiB, 8 * lanes)
        memoryBlocks = (memoryBlocks / (syncPoints * lanes)) * (syncPoints * lanes)
        let segmentLength = memoryBlocks / (lanes * syncPoints)
        let laneLength = segmentLength * syncPoints

        // H0
        var h = Blake2b(outputLength: 64)
        h.update(uint32: UInt32(lanes))
        h.update(uint32: UInt32(p.tagLength))
        h.update(uint32: UInt32(p.memoryKiB))
        h.update(uint32: UInt32(p.iterations))
        h.update(uint32: version)
        h.update(uint32: typeID)
        h.update(uint32: UInt32(password.count)); h.update(password)
        h.update(uint32: UInt32(salt.count)); h.update(salt)
        h.update(uint32: UInt32(secret.count)); h.update(secret)
        h.update(uint32: UInt32(associatedData.count)); h.update(associatedData)
        let h0 = h.finalize()

        let memory = UnsafeMutablePointer<UInt64>.allocate(capacity: memoryBlocks * blockWords)
        memory.initialize(repeating: 0, count: memoryBlocks * blockWords)
        defer {
            memory.initialize(repeating: 0, count: memoryBlocks * blockWords)
            memory.deallocate()
        }

        // First two blocks of each lane
        for lane in 0..<lanes {
            for j in 0..<2 {
                var input = h0
                input += le32(UInt32(j))
                input += le32(UInt32(lane))
                let block = variableHash(input, length: 1024)
                load(block, into: memory + (lane * laneLength + j) * blockWords)
            }
        }

        let scratch = UnsafeMutablePointer<UInt64>.allocate(capacity: blockWords * 2)
        defer { scratch.deallocate() }
        let zero = UnsafeMutablePointer<UInt64>.allocate(capacity: blockWords)
        zero.initialize(repeating: 0, count: blockWords)
        defer { zero.deallocate() }
        let inputBlock = UnsafeMutablePointer<UInt64>.allocate(capacity: blockWords)
        defer { inputBlock.deallocate() }
        let addressBlock = UnsafeMutablePointer<UInt64>.allocate(capacity: blockWords)
        defer { addressBlock.deallocate() }

        for pass in 0..<p.iterations {
            for slice in 0..<syncPoints {
                for lane in 0..<lanes {
                    let independent = pass == 0 && slice < syncPoints / 2
                    if independent {
                        inputBlock.initialize(repeating: 0, count: blockWords)
                        inputBlock[0] = UInt64(pass)
                        inputBlock[1] = UInt64(lane)
                        inputBlock[2] = UInt64(slice)
                        inputBlock[3] = UInt64(memoryBlocks)
                        inputBlock[4] = UInt64(p.iterations)
                        inputBlock[5] = UInt64(typeID)
                    }
                    var startIndex = 0
                    if pass == 0 && slice == 0 {
                        startIndex = 2
                        if independent { nextAddresses(addressBlock, inputBlock, zero, scratch) }
                    }
                    var currOffset = lane * laneLength + slice * segmentLength + startIndex
                    var prevOffset = currOffset % laneLength == 0 ? currOffset + laneLength - 1 : currOffset - 1

                    var i = startIndex
                    while i < segmentLength {
                        if currOffset % laneLength == 1 { prevOffset = currOffset - 1 }
                        let pseudoRand: UInt64
                        if independent {
                            if i % blockWords == 0 { nextAddresses(addressBlock, inputBlock, zero, scratch) }
                            pseudoRand = addressBlock[i % blockWords]
                        } else {
                            pseudoRand = memory[prevOffset * blockWords]
                        }
                        var refLane = Int((pseudoRand >> 32) % UInt64(lanes))
                        if pass == 0 && slice == 0 { refLane = lane }
                        let refIndex = indexAlpha(pass: pass, slice: slice, index: i, pseudoRand: UInt32(truncatingIfNeeded: pseudoRand), sameLane: refLane == lane, segmentLength: segmentLength, laneLength: laneLength)
                        let refBlock = memory + (laneLength * refLane + refIndex) * blockWords
                        let currBlock = memory + currOffset * blockWords
                        fillBlock(prev: memory + prevOffset * blockWords, ref: refBlock, next: currBlock, withXor: pass != 0, scratch: scratch)
                        i += 1
                        currOffset += 1
                        prevOffset += 1
                    }
                }
            }
        }

        // Finalize: XOR last blocks of all lanes
        var final = [UInt64](repeating: 0, count: blockWords)
        for lane in 0..<lanes {
            let last = memory + (lane * laneLength + laneLength - 1) * blockWords
            for w in 0..<blockWords { final[w] ^= last[w] }
        }
        var bytes = [UInt8](repeating: 0, count: 1024)
        for w in 0..<blockWords {
            for b in 0..<8 { bytes[w * 8 + b] = UInt8((final[w] >> (8 * UInt64(b))) & 0xff) }
        }
        return variableHash(bytes, length: p.tagLength)
    }

    // MARK: - Internals

    private static func le32(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)]
    }

    /// H' — variable-length hash built on BLAKE2b.
    static func variableHash(_ input: [UInt8], length: Int) -> [UInt8] {
        if length <= 64 {
            var b = Blake2b(outputLength: length)
            b.update(uint32: UInt32(length))
            b.update(input)
            return b.finalize()
        }
        var out = [UInt8]()
        out.reserveCapacity(length)
        var b = Blake2b(outputLength: 64)
        b.update(uint32: UInt32(length))
        b.update(input)
        var v = b.finalize()
        let r = (length + 31) / 32 - 2
        out += v[0..<32]
        if r > 1 {
            for _ in 1..<r {
                v = Blake2b.hash(v, outputLength: 64)
                out += v[0..<32]
            }
        }
        let lastLength = length - 32 * r
        out += Blake2b.hash(v, outputLength: lastLength)
        return out
    }

    private static func load(_ bytes: [UInt8], into block: UnsafeMutablePointer<UInt64>) {
        for w in 0..<blockWords {
            var value: UInt64 = 0
            for b in 0..<8 { value |= UInt64(bytes[w * 8 + b]) << (8 * UInt64(b)) }
            block[w] = value
        }
    }

    private static func indexAlpha(pass: Int, slice: Int, index: Int, pseudoRand: UInt32, sameLane: Bool, segmentLength: Int, laneLength: Int) -> Int {
        var referenceAreaSize: Int
        if pass == 0 {
            if slice == 0 {
                referenceAreaSize = index - 1
            } else if sameLane {
                referenceAreaSize = slice * segmentLength + index - 1
            } else {
                referenceAreaSize = slice * segmentLength + (index == 0 ? -1 : 0)
            }
        } else {
            if sameLane {
                referenceAreaSize = laneLength - segmentLength + index - 1
            } else {
                referenceAreaSize = laneLength - segmentLength + (index == 0 ? -1 : 0)
            }
        }
        var relative = UInt64(pseudoRand)
        relative = (relative * relative) >> 32
        let area = UInt64(referenceAreaSize)
        relative = area - 1 - ((area * relative) >> 32)
        var start = 0
        if pass != 0 {
            start = slice == syncPoints - 1 ? 0 : (slice + 1) * segmentLength
        }
        return (start + Int(relative)) % laneLength
    }

    private static func nextAddresses(_ address: UnsafeMutablePointer<UInt64>, _ input: UnsafeMutablePointer<UInt64>, _ zero: UnsafeMutablePointer<UInt64>, _ scratch: UnsafeMutablePointer<UInt64>) {
        input[6] &+= 1
        fillBlock(prev: zero, ref: input, next: address, withXor: false, scratch: scratch)
        fillBlock(prev: zero, ref: address, next: address, withXor: false, scratch: scratch)
    }

    @inline(__always)
    private static func fBlaMka(_ x: UInt64, _ y: UInt64) -> UInt64 {
        let m: UInt64 = 0xFFFF_FFFF
        return x &+ y &+ 2 &* ((x & m) &* (y & m))
    }

    @inline(__always)
    private static func rotr(_ x: UInt64, _ n: UInt64) -> UInt64 { (x >> n) | (x << (64 - n)) }

    @inline(__always)
    private static func gb(_ v: UnsafeMutablePointer<UInt64>, _ a: Int, _ b: Int, _ c: Int, _ d: Int) {
        v[a] = fBlaMka(v[a], v[b]); v[d] = rotr(v[d] ^ v[a], 32)
        v[c] = fBlaMka(v[c], v[d]); v[b] = rotr(v[b] ^ v[c], 24)
        v[a] = fBlaMka(v[a], v[b]); v[d] = rotr(v[d] ^ v[a], 16)
        v[c] = fBlaMka(v[c], v[d]); v[b] = rotr(v[b] ^ v[c], 63)
    }

    @inline(__always)
    private static func round(_ v: UnsafeMutablePointer<UInt64>, _ idx: (Int, Int, Int, Int, Int, Int, Int, Int, Int, Int, Int, Int, Int, Int, Int, Int)) {
        gb(v, idx.0, idx.4, idx.8, idx.12)
        gb(v, idx.1, idx.5, idx.9, idx.13)
        gb(v, idx.2, idx.6, idx.10, idx.14)
        gb(v, idx.3, idx.7, idx.11, idx.15)
        gb(v, idx.0, idx.5, idx.10, idx.15)
        gb(v, idx.1, idx.6, idx.11, idx.12)
        gb(v, idx.2, idx.7, idx.8, idx.13)
        gb(v, idx.3, idx.4, idx.9, idx.14)
    }

    @_optimize(speed)
    private static func fillBlock(prev: UnsafeMutablePointer<UInt64>, ref: UnsafeMutablePointer<UInt64>, next: UnsafeMutablePointer<UInt64>, withXor: Bool, scratch: UnsafeMutablePointer<UInt64>) {
        let r = scratch
        let tmp = scratch + blockWords
        for i in 0..<blockWords { r[i] = ref[i] ^ prev[i] }
        if withXor {
            for i in 0..<blockWords { tmp[i] = r[i] ^ next[i] }
        } else {
            for i in 0..<blockWords { tmp[i] = r[i] }
        }
        for i in 0..<8 {
            let b = 16 * i
            round(r, (b, b + 1, b + 2, b + 3, b + 4, b + 5, b + 6, b + 7, b + 8, b + 9, b + 10, b + 11, b + 12, b + 13, b + 14, b + 15))
        }
        for i in 0..<8 {
            let b = 2 * i
            round(r, (b, b + 1, b + 16, b + 17, b + 32, b + 33, b + 48, b + 49, b + 64, b + 65, b + 80, b + 81, b + 96, b + 97, b + 112, b + 113))
        }
        for i in 0..<blockWords { next[i] = tmp[i] ^ r[i] }
    }
}
