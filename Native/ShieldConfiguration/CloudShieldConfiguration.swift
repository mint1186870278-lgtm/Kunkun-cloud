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
        let chinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
        let ink = UIColor(red: 28 / 255, green: 31 / 255, blue: 28 / 255, alpha: 1)
        let paper = UIColor(red: 250 / 255, green: 250 / 255, blue: 249 / 255, alpha: 1)
        return ShieldConfiguration(
            backgroundBlurStyle: nil,
            backgroundColor: paper,
            icon: UIImage(named: "ShieldCloud", in: Bundle(for: CloudShieldConfiguration.self), compatibleWith: nil),
            title: .init(text: chinese ? "该睡觉啦。" : "It's time for bed.", color: ink),
            subtitle: .init(text: chinese ? "今天已经很努力了。" : "You've done enough today.", color: ink),
            primaryButtonLabel: .init(text: chinese ? "临时放行五分钟" : "Unlock for five minutes", color: .white),
            primaryButtonBackgroundColor: ink,
            secondaryButtonLabel: .init(text: chinese ? "退出当前 App" : "Close this app", color: ink))
    }
}
