import Foundation

extension Debian {
    static let packages = #"""
    export LC_ALL=C
    dpkg-query -W -f='${db:Status-Status}\t${binary:Package}\t${Version}\t${Architecture}\n' || exit 1
    printf '%s\n' '---upgrades---'
    apt list --upgradable 2>/dev/null || { echo 'VAULTMONITOR_APT' >&2; exit 1; }
    """#

    enum PackageAction {
        case refresh, install(String), installComponents([String]), upgrade(String), remove(String)

        var title: String {
            switch self {
            case .refresh: tr("Refresh APT Index")
            case .install(let name): tr("Install \(name)")
            case .installComponents(let names): tr("Install \(names.joined(separator: ", "))")
            case .upgrade(let name): tr("Upgrade \(name)")
            case .remove(let name): tr("Remove \(name)")
            }
        }

        func command() throws -> String {
            let args: String
            switch self {
            case .refresh: args = "update"
            case .installComponents(let packages):
                guard !packages.isEmpty, packages.allSatisfy(Self.validPackage) else {
                    throw Failure(tr("Enter an exact package name, such as htop."))
                }
                let install = "apt-get install --no-remove -- " + packages.joined(separator: " ")
                return """
                if [ "$(id -u)" = 0 ]; then
                    apt-get update && exec \(install)
                else
                    sudo apt-get update && exec sudo \(install)
                fi
                """
            case .install(let package), .upgrade(let package), .remove(let package):
                guard Self.validPackage(package) else {
                    throw Failure(tr("Enter an exact package name, such as htop."))
                }
                switch self {
                case .remove: args = "remove -- \(package)"
                case .upgrade: args = "install --only-upgrade -- \(package)"
                default: args = "install -- \(package)"
                }
            }
            return "if [ \"$(id -u)\" = 0 ]; then exec apt-get \(args); else exec sudo apt-get \(args); fi"
        }

        private static func validPackage(_ package: String) -> Bool {
            package.wholeMatch(of: /[a-z0-9][a-z0-9+.-]+(:[a-z0-9][a-z0-9-]*)?/) != nil &&
                !package.hasSuffix("-") && !package.contains("..")
        }
    }
}
