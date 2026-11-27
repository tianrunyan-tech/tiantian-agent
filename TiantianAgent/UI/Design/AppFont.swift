// ──────────────────────────────────────────────────────────────
// UI/Design/AppFont.swift
//
// 【层】UI / Design（设计系统）
// 【职责】设计稿字体：Plus Jakarta Sans（拉丁、数字）+ Noto Sans SC（中文），
//         以及和设计稿 CSS line-height 一致的行高换算（appText）。
// 【文件】Resources/Fonts/（可变字重，启动时注册）
// ──────────────────────────────────────────────────────────────

import CoreText
import SwiftUI
import UIKit

/// 设计稿字体：Plus Jakarta Sans（拉丁、数字）+ Noto Sans SC（中文）。
/// 两个都是可变字重字体（Resources/Fonts），启动时注册；
/// 以 Plus Jakarta Sans 为主字体，缺的字（中文）按同字重回落到 Noto Sans SC。
enum AppFont {
    private static let wghtAxis = 0x7767_6874 // 'wght'
    private static var cache: [String: UIFont] = [:]

    static func register() {
        for name in ["PlusJakartaSans", "NotoSansSC"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else {
                assertionFailure("缺少字体文件 \(name).ttf"); continue
            }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        // 系统导航栏（设置页）也用设计字体
        UINavigationBar.appearance().titleTextAttributes = [.font: uiFont(17, 600)]
        UIBarButtonItem.appearance().setTitleTextAttributes([.font: uiFont(17, 500)], for: .normal)
    }

    static func weightValue(_ w: Font.Weight) -> CGFloat {
        switch w {
        case .ultraLight: return 200
        case .thin: return 250
        case .light: return 300
        case .medium: return 500
        case .semibold: return 600
        case .bold: return 700
        case .heavy: return 800
        case .black: return 900
        default: return 400
        }
    }

    private static func descriptor(family: String, weight: CGFloat) -> UIFontDescriptor {
        UIFontDescriptor(fontAttributes: [
            .family: family,
            kCTFontVariationAttribute as UIFontDescriptor.AttributeName: [wghtAxis: weight],
        ])
    }

    static func uiFont(_ size: CGFloat, _ weight: CGFloat) -> UIFont {
        let key = "\(size)-\(weight)"
        if let f = cache[key] { return f }
        let cjk = descriptor(family: "Noto Sans SC", weight: weight)
        let latin = descriptor(family: "Plus Jakarta Sans", weight: weight).addingAttributes([.cascadeList: [cjk]])
        let f = UIFont(descriptor: latin, size: size)
        cache[key] = f
        return f
    }

    /// 一行文字实际占的高度。cascade 回落时，iOS 用主字体（Plus Jakarta Sans）的行高排版，
    /// 中文字形也按这个行高排（模拟器实测），所以这里取主字体的 lineHeight。
    static func naturalLineHeight(_ size: CGFloat, _ weight: CGFloat) -> CGFloat {
        uiFont(size, weight).lineHeight
    }

    /// CSS line-height 的「行距」：行高 - 字体自然行高。一半加在行首、一半加在行尾（half-leading）
    static func leading(size: CGFloat, multiple: CGFloat, weight: Font.Weight = .regular) -> CGFloat {
        max(0, size * multiple - naturalLineHeight(size, weightValue(weight)))
    }
}

extension Font {
    static func app(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        Font(AppFont.uiFont(size, AppFont.weightValue(weight)))
    }
}

extension View {
    /// 设计字体 + 设计行高，完全对齐 CSS 的 line-height：
    /// 行与行之间加行距；第一行上方、最后一行下方各加半个行距（所以单行气泡高度也和设计稿一样）
    func appText(_ size: CGFloat, _ weight: Font.Weight = .regular, lineHeight: CGFloat) -> some View {
        let l = AppFont.leading(size: size, multiple: lineHeight, weight: weight)
        return font(.app(size, weight)).lineSpacing(l).padding(.vertical, l / 2)
    }
}
