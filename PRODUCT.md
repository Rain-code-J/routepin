# RoutePin

<!-- impeccable:product-schema 1 -->

## Platform

macOS

## Stack

Swift、SwiftUI、AppKit。免开发者证书的版本优先，使用本机 HTTP 代理和自动代理配置（PAC）。

## Users

在 Mac 上使用主浏览器访问多个专网的用户。用户可能切换系统代理客户端，希望继续在原来的浏览器中工作。

## Product Purpose

把指定 IP 或网段的请求交给相应的 HTTP 代理，避免为几个站点单独维护一个浏览器。未匹配的访问沿用原来的网络路径。

## Operating Context

- 管理多个可选账号密码的 HTTP 代理，检查连接状态，维护地址到代理的映射。
- 从菜单栏访问配置、检查当前分流和最近的请求。登录时启动由用户选择。
- 需要能辨别服务已启动、客户端已接入、请求确实经过指定代理这三种状态。

## Capabilities and Constraints

- 无需浏览器扩展，不主动覆盖系统代理，不自动退出应用。
- 代理密码使用系统钥匙串。示例数据与用户配置隔离。
- 未具备签名条件时不假设能启用 Network Extension。只描述已经接入的客户端能使用的能力。
