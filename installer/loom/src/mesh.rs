//! EasyTier mesh 静态 IPv4 约定：hostname ↔ 末段八位组的唯一事实来源。
//!
//! 前端问卷默认值（`MeshIpv4` 屏）、后端安装前冲突警告、问卷提示文案都从
//! 这里取；新增或改名节点只改 [`NODES`] 一处（文案与默认值同步更新）。

/// 既有 mesh 节点：(hostname, 末段八位组)，按约定顺序排列。
/// 新节点从 [`FIRST_FREE_OCTET`] 起，不要在中间塞人。
/// 目前只有 NAS（.1）和 wujie（.2）两台主机。
pub const NODES: &[(&str, u8)] = &[("nas", 1), ("wujie", 2)];

/// mesh 网段（前三段），末段按 [`NODES`] 分配。
pub const SUBNET: &str = "10.0.0";

/// 未登记主机名/新节点的默认末段。
pub const FIRST_FREE_OCTET: u8 = 3;

/// 主机名对应的默认 mesh 静态地址（CIDR 形式）。
pub fn default_ipv4(hostname: &str) -> String {
    let last = NODES
        .iter()
        .find(|(name, _)| *name == hostname)
        .map(|(_, octet)| *octet)
        .unwrap_or(FIRST_FREE_OCTET);
    format!("{SUBNET}.{last}/24")
}

/// CIDR 的末段被哪个既有节点占用（安装前冲突警告用）；空闲则 `None`。
///
/// 只比较 `SUBNET` 网段内的末段八位组（避免把别网段的 .1 误判成 nas）；
/// 前缀长度由 `ipv4_valid` 另行校验。
pub fn reserved_owner(cidr: &str) -> Option<&'static str> {
    let ip = cidr.split_once('/').map_or(cidr, |(ip, _)| ip);
    let (prefix, last) = ip.rsplit_once('.')?;
    if prefix != SUBNET {
        return None;
    }
    let last: u8 = last.parse().ok()?;
    NODES
        .iter()
        .find(|(_, octet)| *octet == last)
        .map(|(name, _)| *name)
}

/// 问卷/警告里的一行约定提示：
/// `nas=.1 wujie=.2 new nodes from .3`。
pub fn convention_hint() -> String {
    let mut hint = String::new();
    for (name, octet) in NODES {
        hint.push_str(&format!("{name}=.{octet} "));
    }
    format!("{hint}new nodes from .{FIRST_FREE_OCTET}")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_ipv4_follows_convention() {
        assert_eq!(default_ipv4("nas"), "10.0.0.1/24");
        assert_eq!(default_ipv4("wujie"), "10.0.0.2/24");
        assert_eq!(default_ipv4("newnode"), "10.0.0.3/24");
        assert_eq!(default_ipv4("t14"), "10.0.0.3/24");
        // 大小写敏感：hostname 是 flake attr 名。
        assert_eq!(default_ipv4("Wujie"), "10.0.0.3/24");
    }

    #[test]
    fn reserved_owner_maps_last_octet() {
        assert_eq!(reserved_owner("10.0.0.1/24"), Some("nas"));
        assert_eq!(reserved_owner("10.0.0.2/24"), Some("wujie"));
        assert_eq!(reserved_owner("10.0.0.3/24"), None);
        assert_eq!(reserved_owner("10.0.0.4/24"), None);
        // 只在 10.0.0.0/24 内比较，别网段同末段不算占用。
        assert_eq!(reserved_owner("10.126.126.1/24"), None);
        assert_eq!(reserved_owner("192.168.1.1/24"), None);
        assert_eq!(reserved_owner("10.0.1.1/24"), None);
        // 畸形输入不 panic。
        assert_eq!(reserved_owner("not-an-ip"), None);
        assert_eq!(reserved_owner("10.0.0.300/24"), None);
        assert_eq!(reserved_owner(""), None);
    }

    #[test]
    fn hint_lists_every_node() {
        let hint = convention_hint();
        assert_eq!(hint, "nas=.1 wujie=.2 new nodes from .3");
        for (name, octet) in NODES {
            assert!(hint.contains(&format!("{name}=.{octet}")), "{hint}");
        }
    }

    #[test]
    fn default_ipv4_not_owned_by_someone_else() {
        for (name, _) in NODES {
            assert_eq!(reserved_owner(&default_ipv4(name)), Some(*name));
        }
        // 新节点的默认值必须空闲。
        assert_eq!(reserved_owner(&default_ipv4("brand-new")), None);
    }
}
