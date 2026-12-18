import KettuKit
import SwiftUI

/// 代理在电脑上操控应用时，悬浮在输入框上方的独立胶囊状态条：
/// 代理操作中为狐狸橙 + Stop，用户在电脑端接管后切换为墨色 + Hand back。
/// 手机端不展示实时画面，因此不提供 Take over。
struct ComputerTab: View {
  let model: SessionModel
  let agentId: String
  let computer: ComputerUse
  @State private var busy = false

  private static let foxTop = Color(hex: 0xFF7A3D)

  var body: some View {
    let held = computer.heldByYou
    let agent = model.host.harnessName(agentId)
    let app = Text(verbatim: computer.app ?? "").fontWeight(.semibold)
    HStack(spacing: 9) {
      Image(icon: .browser)
        .font(Typography.icon(15))
        .foregroundStyle(held ? Palette.ink : Palette.fox)
        .frame(width: Typography.iconSpace(22), height: Typography.iconSpace(22))
        .background(held ? Palette.onFill : .white, in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
      Group {
        if held {
          VStack(alignment: .leading, spacing: 0) {
            Text("You took over \(Text(verbatim: computer.app ?? ""))").font(.system(size: 14.5, weight: .semibold))
            Text("\(agent) is waiting").font(.system(size: 12)).opacity(0.7)
          }
        } else if computer.action == "read" {
          Text("\(agent) is looking at \(app)").font(.system(size: 14.5))
        } else {
          Text("\(agent) is using \(app)").font(.system(size: 14.5))
        }
      }
      .lineLimit(1)
      Spacer(minLength: 4)
      Button(action: act) {
        HStack(spacing: 5) {
          if busy {
            ProgressView().controlSize(.mini)
          } else {
            Image(icon: held ? .undo : .stop)
              .font(Typography.icon(held ? 14 : 13))
          }
          Text(held ? "Hand back" : "Stop").font(.system(size: 14, weight: .semibold)).fixedSize()
        }
        .foregroundStyle(held ? Palette.ink : Palette.fox)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(held ? Palette.onFill : .white, in: Capsule())
        .contentShape(Capsule().inset(by: -6))
      }
      .buttonStyle(.plain)
      .disabled(busy || !model.host.state.isConnected)
    }
    .foregroundStyle(held ? Palette.onFill : .white)
    .padding(.leading, 12)
    .padding(.trailing, 7)
    .frame(height: 44)
    .background {
      // 使用独立悬浮胶囊，与下方 30pt 液态玻璃输入托盘保持 8pt 间距，避免底角与大圆角错位露缝
      let shape = Capsule()
      Group {
        if held {
          shape.fill(Palette.inkFill)
        } else {
          shape.fill(LinearGradient(colors: [Self.foxTop, Palette.fox], startPoint: .top, endPoint: .bottom))
        }
      }
      .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
    }
    .padding(.horizontal, 12)
    .padding(.bottom, 8)
    .accessibilityElement(children: .contain)
  }

  private func act() {
    busy = true
    Task {
      defer { busy = false }
      do {
        if computer.heldByYou {
          try await model.host.client.handBackComputer(model.id)
        } else {
          try await model.host.client.stopComputer(model.id)
        }
      } catch {
        model.fail(error)
      }
    }
  }
}
