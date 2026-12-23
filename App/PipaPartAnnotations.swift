// Created by Zehui Wu (吴泽荟) on 2026/11/16.

import Foundation
import CoreGraphics

/// The semantic layer of the viewing page.
///
/// The 3D asset handles appearance only and takes no part in hit testing. Each tappable part has a stable ID,
/// bilingual notes and an anchor here; hit regions are defined in reference pixels and share one coordinate system with Pipa3DGeometry.
/// The camera only unprojects a touch back into instrument space; this file knows nothing about the camera.
///
/// Coordinates follow Pipa3DGeometry's 506 × 1557 reference image pixels:
/// y = 0 at the top of the head, y = 1557 at the bottom of the body, nut y = 268, bridge y = 1441.
/// Front and back share the same x/y and differ only in z; side anchors sit at half the rib thickness.
///
/// Depends only on Foundation and CoreGraphics, so it can be typechecked alongside Pipa3DGeometry.swift
/// without SwiftUI or AudioEngine.

/// The viewing page groups rotatable views into three faces. Hotspots, hit testing and the part list are all filtered by face,
/// so the head on the front cannot be tapped while looking at the back.
enum PipaViewFace {
    case front
    case back
    case side

    /// Bucket the rotation about the vertical axis into three faces. Thresholds fall between the faces where hotspots switch,
    /// so small wobble does not make hotspots jump back and forth.
    static func fromYaw(_ yaw: Double) -> PipaViewFace {
        let a = abs(yaw)
        if a < 55 * .pi / 180 { return .front }
        if a < 125 * .pi / 180 { return .side }
        return .back
    }
}

/// Keep only the parts genuinely visible and worth describing on each face. rawValue is the persistence key —
/// do not change it when writing bookmarks or localisation tables.
enum PipaPart: String, CaseIterable, Identifiable {
    case head
    case pegs
    case nut
    case xiang
    case pin
    case soundboard
    case bridge
    case phoenix
    case back
    case body

    var id: String { rawValue }
}

struct PipaPartInfo {
    let part: PipaPart
    /// Which viewing face this part belongs to. Tuning pegs are visible on both front and back, so they have two entries.
    let face: PipaViewFace
    let zhName: String
    let enName: String
    let zhDetail: String
    let enDetail: String
    /// Where the intro card's leader line points, in reference pixels.
    let anchorPixel: CGPoint
    /// Anchor depth in instrument space: 0 on the front, -bodyThickness on the back.
    let anchorZ: Double
}

enum PipaPartAnnotations {

    // MARK: - Introduction Data

    /// Seven parts on the front, three on the back, one on the side. Tuning pegs have an entry on each face, with copy matching what is seen.
    static let all: [PipaPartInfo] = [
        // MARK: Front
        PipaPartInfo(
            part: .head, face: .front, zhName: "琴头", enName: "Head",
            zhDetail: "琴头多做成形如祥云的如意头，取如意吉祥之意，也承托四根弦轴。燕尾头、凤尾头、龙头等形制亦见于传统琵琶。",
            enDetail: "The head is usually carved as a jade-like ruyi cloud, a Chinese emblem of good fortune, and frames the four pegs. Swallow-tail, phoenix-tail and dragon forms appear on older instruments.",
            anchorPixel: CGPoint(x: 247, y: 70), anchorZ: 0),

        PipaPartInfo(
            part: .pegs, face: .front, zhName: "弦轴", enName: "Tuning pegs",
            zhDetail: "弦轴又称轸子，四根分别系子弦、中弦、老弦、缠弦。转轴调弦，正是《琵琶行》里转轴拨弦三两声的那一步；传统用料为牛角或红木，须韧性适中。",
            enDetail: "Also called zhenzi, the four pegs tension the zi, zhong, lao and chan strings. Turning them is the act described in Bai Juyi's Tang poem Pipa Xing. Horn and hardwood are the traditional materials.",
            anchorPixel: CGPoint(x: 140, y: 190), anchorZ: 0),

        PipaPartInfo(
            part: .nut, face: .front, zhName: "山口", enName: "Nut",
            zhDetail: "山口在第一相之上，刻四道弦槽安放琴弦，是空弦振动的起点。古人以山喻其高、以口喻其纳弦，一个名字说尽了它的位置与用处。",
            enDetail: "Above the first xiang, the nut carries four grooves that fix the speaking length of each open string. Its Chinese name means mountain mouth, describing both its height and its role.",
            anchorPixel: CGPoint(x: 253, y: 268), anchorZ: 0),

        PipaPartInfo(
            part: .xiang, face: .front, zhName: "相", enName: "Xiang",
            zhDetail: "相是琴颈上部六个按音音位，相邻两音相隔半音，多用牛角、象牙或红木制成。明代朱载堉最早用数学阐明十二平均律，今日琵琶相与品的排布正沿这一律制。",
            enDetail: "Six xiang bars on the upper neck, a semitone apart, are cut from horn, ivory or hardwood. The Ming scholar Zhu Zaiyu gave the first mathematical account of equal temperament, the system behind the modern Pipa's layout.",
            anchorPixel: CGPoint(x: 247, y: 458), anchorZ: 0),

        PipaPartInfo(
            part: .pin, face: .front, zhName: "品", enName: "Pin",
            zhDetail: "品是音箱上的二十四个按音音位，竹制，相邻两品为半音。白居易写大弦嘈嘈如急雨、小弦切切如私语，音阶就落在一根根竹品之间。",
            enDetail: "Twenty-four bamboo frets run down the body, each a semitone from the next. Bai Juyi heard the loud strings like sudden rain and the soft ones like whispering across just such a scale.",
            anchorPixel: CGPoint(x: 247, y: 850), anchorZ: 0),

        PipaPartInfo(
            part: .soundboard, face: .front, zhName: "面板", enName: "Soundboard",
            zhDetail: "面板多用桐木，与背板合抱成梨形音箱，把琴弦的振动送向空中。琵琶二字与果名枇杷同音，梨形琴身取的正是果实圆满的意象。",
            enDetail: "A paulownia soundboard joins the hardwood back into a pear-shaped resonator and radiates the strings. The instrument's name shares its sound with the loquat, whose rounded form the body echoes.",
            anchorPixel: CGPoint(x: 300, y: 1120), anchorZ: 0),

        PipaPartInfo(
            part: .bridge, face: .front, zhName: "覆手", enName: "Bridge",
            zhDetail: "覆手在面板下端，承托四根琴弦并把振动传入琴面。转轴拨弦三两声，未成曲调先有情，拨弦处正在这覆手之上。",
            enDetail: "The bridge sits low on the soundboard, carrying the strings and passing their vibration into the wood. It is here that the first notes of Pipa Xing are struck.",
            anchorPixel: CGPoint(x: 247, y: 1441), anchorZ: 0),

        // MARK: Back
        PipaPartInfo(
            part: .pegs, face: .back, zhName: "弦轴", enName: "Tuning pegs",
            zhDetail: "从背面可见四根弦轴左右各二，穿过琴头咬住弦孔。传统做法不靠金属螺杆，而用木轴的锥度自锁，调准后不易走音。",
            enDetail: "From behind, four pegs pass through the head in two pairs. Traditional pegs lock by their taper rather than by a screw, holding the tuning once it is set.",
            // The back photo is flipped horizontally when mapped: a peg on the photo's left (pixel x≈140) appears at
            // reference x≈506-140=366, the upper-left peg of the back view. Use 350 to land inside the peg's semantic hit region
            // (103 from the centre line, within 40...118).
            anchorPixel: CGPoint(x: 350, y: 200), anchorZ: -Pipa3DGeometry.bodyThickness),

        PipaPartInfo(
            part: .phoenix, face: .back, zhName: "凤凰台", enName: "Phoenix platform",
            zhDetail: "凤凰台在琴头后方，又名琴枕，常刻制作者姓名与制作年月，是传统器物的款识。凤为祥瑞之鸟，此名取凤鸣岐山的吉意；用料有红木、牛角与骨制品。",
            enDetail: "Behind the head, the phoenix platform records the maker's name and date, continuing the Chinese tradition of inscriptions. The phoenix is an auspicious bird whose song was said to herald good times. Hardwood, horn and bone are used.",
            anchorPixel: CGPoint(x: 247, y: 178), anchorZ: -Pipa3DGeometry.bodyThickness),

        PipaPartInfo(
            part: .back, face: .back, zhName: "背板", enName: "Back",
            zhDetail: "背板多用紫檀、红木等硬木，取整木剖成半瓢形，与面板粘合为共鸣箱。木纹如流水行云，是琵琶音色温厚的来处。",
            enDetail: "Cut from a single piece of dense hardwood, the back is hollowed into a half-gourd and joined to the soundboard. Its flowing grain helps give the Pipa its warm tone.",
            anchorPixel: CGPoint(x: 247, y: 1120), anchorZ: -Pipa3DGeometry.bodyThickness),

        // MARK: Side
        PipaPartInfo(
            part: .body, face: .side, zhName: "琴腹", enName: "Body",
            zhDetail: "琴腹由面板、背板与侧板围成梨形共鸣腔，侧板厚约数厘米，让音量与余韵得以生长。古人称琴身为半瓢，指的正是这中空如瓢的形制。",
            enDetail: "The body is a pear-shaped cavity closed by the soundboard, back and ribs. A few centimetres deep, it lets the strings bloom. Classical texts call the shape a half gourd.",
            anchorPixel: CGPoint(x: 247, y: 1120), anchorZ: -Pipa3DGeometry.bodyThickness / 2)
    ]

    /// Tuning pegs have one entry on each face, so uniqueKeysWithValues cannot build the dictionary directly.
    private static func firstEntry(for part: PipaPart, on face: PipaViewFace? = nil)
        -> PipaPartInfo? {
        if let face {
            return all.first { $0.part == part && $0.face == face }
        }
        return all.first { $0.part == part }
    }

    static func info(_ part: PipaPart, face: PipaViewFace? = nil) -> PipaPartInfo {
        firstEntry(for: part, on: face)
            ?? firstEntry(for: part)!
    }

    /// All tappable parts on the current face, in the order of the intro-card bar.
    static func entries(on face: PipaViewFace) -> [PipaPartInfo] {
        all.filter { $0.face == face }
    }

    static func listedParts(on face: PipaViewFace) -> [PipaPart] {
        entries(on: face).map(\.part)
    }

    /// Convert the intro card's anchor to local 3D coordinates, matching Pipa3DGeometry's instrument space.
    static func anchorLocal(_ part: PipaPart, face: PipaViewFace) -> Pipa3DPoint {
        let e = info(part, face: face)
        return Pipa3DGeometry.local(xPixel: e.anchorPixel.x,
                                    yPixel: e.anchorPixel.y,
                                    z: e.anchorZ)
    }

    // MARK: - Semantic Hit Testing

    /// Resolve reference-pixel coordinates in instrument space by face. Seven parts on the front, three on the back, one on the side;
    /// removed parts are no longer hit.
    static func hit(x: Double, y: Double, face: PipaViewFace) -> PipaPart? {
        switch face {
        case .front: return hitFront(x: x, y: y)
        case .back: return hitBack(x: x, y: y)
        case .side: return hitSide(x: x, y: y)
        }
    }

    private static func hitFront(x: Double, y: Double) -> PipaPart? {
        if hitPegs(x: x, y: y) { return .pegs }
        if abs(y - Pipa3DGeometry.nutPixel) < 12,
           x >= 208, x <= 286 { return .nut }
        if abs(y - Pipa3DGeometry.bridgePixel) < 28,
           x >= 172, x <= 322 { return .bridge }
        if hitXiang(x: x, y: y) { return .xiang }
        if hitPin(x: x, y: y) { return .pin }

        let half = Pipa3DGeometry.bodyHalfWidth(atY: min(max(y, 0), 1557))
        if y > Pipa3DGeometry.stopRows[7], abs(x - 247) <= half + 8 {
            return .soundboard
        }
        if y >= headTop, y < Pipa3DGeometry.nutPixel - 4 { return .head }
        return nil
    }

    private static func hitBack(x: Double, y: Double) -> PipaPart? {
        if hitPegs(x: x, y: y) { return .pegs }
        if y >= 120, y <= 248, abs(x - 247) <= 30 { return .phoenix }
        let half = Pipa3DGeometry.bodyHalfWidth(atY: min(max(y, 0), 1557))
        if y > Pipa3DGeometry.stopRows[7], abs(x - 247) <= half + 8 {
            return .back
        }
        return nil
    }

    private static func hitSide(x: Double, y: Double) -> PipaPart? {
        let half = Pipa3DGeometry.bodyHalfWidth(atY: min(max(y, 0), 1557))
        guard y > Pipa3DGeometry.nutPixel, abs(x - 247) <= half + 24 else { return nil }
        return .body
    }

    // MARK: - Small Part Regions

    /// Four tuning pegs on either side of the head, y about 92 to 228, 40 to 118 pixels from the centre line.
    private static func hitPegs(x: Double, y: Double) -> Bool {
        guard y >= 92, y <= 228 else { return false }
        let d = abs(x - 247)
        return d >= 40 && d <= 118
    }

    /// Lower reference-pixel bound of the head top.
    private static let headTop: Double = 40

    /// Entries 1–6 of stopRows are the six xiang, entries 7–30 are the twenty-four pin frets.
    private static func hitXiang(x: Double, y: Double) -> Bool {
        guard abs(x - 247) <= 52 else { return false }
        return (1...6).contains { abs(y - Pipa3DGeometry.stopRows[$0]) < 8 }
    }

    private static func hitPin(x: Double, y: Double) -> Bool {
        guard abs(x - 247) <= Pipa3DGeometry.bodyHalfWidth(atY: y) else { return false }
        return (7...30).contains { abs(y - Pipa3DGeometry.stopRows[$0]) < 9 }
    }
}
