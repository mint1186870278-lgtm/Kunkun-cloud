import ManagedSettings
import ManagedSettingsUI
import UIKit

final class CloudShieldConfiguration: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration {
        shield
    }

    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration {
        shield
    }

    private var shield: ShieldConfiguration {
        ShieldConfiguration(
            backgroundBlurStyle: .systemMaterial,
            backgroundColor: .systemBackground,
            icon: UIImage(systemName: "moon.stars"),
            title: .init(text: "困困云 · 该休息了", color: .label),
            subtitle: .init(text: "如已启用测试，可申请临时放行。", color: .secondaryLabel),
            primaryButtonLabel: .init(text: "临时放行五分钟", color: .white),
            primaryButtonBackgroundColor: .systemIndigo,
            secondaryButtonLabel: .init(text: "退出当前 App", color: .label))
    }
}
