import SwiftUI
import MapKit
import CoreLocation
import UIKit

// MARK: - 周边快捷分类

struct NearbyCategory: Identifiable {
var id: String { title}
var title: String
var icon: String
var keyword: String
var poiCategories: [MKPointOfInterestCategory]

static let all: [NearbyCategory] = [
NearbyCategory(title: "美食", icon: "fork.knife", keyword: "美食",
poiCategories: [.restaurant, .cafe, .bakery]),
NearbyCategory(title: "加油站", icon: "fuelpump.fill", keyword: "加油站",
poiCategories: [.gasStation]),
NearbyCategory(title: "停车场", icon: "p.circle.fill", keyword: "停车场",
poiCategories: [.parking]),
NearbyCategory(title: "厕所", icon: "toilet.fill", keyword: "厕所",
poiCategories: [.restroom]),
NearbyCategory(title: "超市", icon: "cart.fill", keyword: "超市",
poiCategories: [.foodMarket, .store]),
NearbyCategory(title: "药店", icon: "cross.case.fill", keyword: "药店",
poiCategories: [.pharmacy]),
NearbyCategory(title: "充电站", icon: "bolt.car.fill", keyword: "充电站",
poiCategories: [.evCharger]),
NearbyCategory(title: "医院", icon: "cross.fill", keyword: "医院",
poiCategories: [.hospital]),
NearbyCategory(title: "银行", icon: "building.columns.fill", keyword: "银行",
poiCategories: [.bank, .atm]),
NearbyCategory(title: "酒店", icon: "bed.double.fill", keyword: "酒店",
poiCategories: [.hotel]),
]
}

// MARK: - 限行判断

struct RestrictionStatus {
var isRestrictedToday: Bool
var headline: String
var detail: String
}

/// 判断今天是否限行。北京式：工作日两尾号轮换（周一1/6、周二2/7、周三3/8、周四4/9、周五5/0 的常见排法，
/// 各地轮换周期不同，所以文案注明以当地公告为准，也可用自定义改）。
func restrictionStatus(settings: RestrictionSettings, plate: String, date: Date = Date()) -> RestrictionStatus? {
guard settings.enabled else { return nil}
let tail: Int
if settings.plateTail >= 0 {
tail = settings.plateTail
} else if let lastDigit = plate.reversed().first(where: { $0.isNumber}),
let value = Int(String(lastDigit)) {
tail = value
} else {
return RestrictionStatus(isRestrictedToday: false,
headline: "限行提醒未设置尾号",
detail: "在「我的」页填车牌或尾号后，这里会显示今天限不限行")
}
let weekday = Calendar.current.component(.weekday, from: date) // 1=周日 … 7=周六
let isWeekend = weekday == 1 || weekday == 7
let cityText = settings.city.isEmpty ? "" : "\(settings.city) · "

switch settings.ruleType {
case .beijingRotation:
if isWeekend {
return RestrictionStatus(isRestrictedToday: false,
headline: "今天不限行",
detail: "\(cityText)尾号 \(tail) · 周末一般不限行，以当地公告为准")
}
let restricted: [Int: [Int]] = [2: [1, 6], 3: [2, 7], 4: [3, 8], 5: [4, 9], 6: [5, 0]]
let todayTails = restricted[weekday] ?? []
let hit = todayTails.contains(tail)
return RestrictionStatus(
isRestrictedToday: hit,
headline: hit ? "今天限行！尾号 \(tail)" : "今天不限行",
detail: "\(cityText)今日限行尾号 \(todayTails.map(String.init).joined(separator: " 和 "))，以当地交管公告为准")
case .oddEven:
let day = Calendar.current.component(.day, from: date)
let hit = (day % 2) != (tail % 2)
return RestrictionStatus(
isRestrictedToday: hit,
headline: hit ? "今天限行！尾号 \(tail)" : "今天不限行",
detail: "\(cityText)单双号限行：今天 \(day) 号，以当地交管公告为准")
case .custom:
if isWeekend {
return RestrictionStatus(isRestrictedToday: false,
headline: "今天不限行",
detail: "\(cityText)尾号 \(tail) · 自定义规则周末不限行，以当地公告为准")
}
let todayTails = settings.customWeekdayTails[String(weekday)] ?? []
let hit = todayTails.contains(tail)
return RestrictionStatus(
isRestrictedToday: hit,
headline: hit ? "今天限行！尾号 \(tail)" : "今天不限行",
detail: todayTails.isEmpty
? "\(cityText)自定义规则今天不限行尾号，以当地交管公告为准"
: "\(cityText)今日限行尾号 \(todayTails.map(String.init).joined(separator: " 和 "))，以当地交管公告为准")
}
}

struct RestrictionCapsule: View {
var status: RestrictionStatus
var body: some View {
HStack(spacing: 6) {
Image(systemName: status.isRestrictedToday ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
.font(.system(size: 14, weight: .bold))
Text(status.headline)
.font(.system(size: 14, weight: .bold))
.lineLimit(1)
}
.foregroundColor(.white)
.padding(.horizontal, 13).padding(.vertical, 8)
.background(status.isRestrictedToday ? Color(red: 0.88, green: 0.19, blue: 0.19)
: Color(red: 0.09, green: 0.55, blue: 0.35),
in: Capsule())
.shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 5)
}
}

// MARK: - 违章查询（诚实版入口，跳交管12123）

func openTraffic12123() {
// 交管12123 的 URL scheme；装了就打开 App，没装打开官网
if let appURL = URL(string: "tmri12123://"),
UIApplication.shared.canOpenURL(appURL) {
UIApplication.shared.open(appURL)
} else if let webURL = URL(string: "https://gab.122.gov.cn") {
UIApplication.shared.open(webURL)
}
}

// MARK: - 指南针

func headingDirectionText(_ degrees: Double) -> String {
let names = ["北", "东北", "东", "东南", "南", "西南", "西", "西北"]
let index = Int(((degrees.truncatingRemainder(dividingBy: 360) + 360)
.truncatingRemainder(dividingBy: 360) + 22.5) / 45) % 8
return names[index]
}

struct CompassBadge: View {
var headingDegrees: Double?
var onTap: () -> Void

var body: some View {
Button {
haptic()
onTap()
} label: {
VStack(spacing: 1) {
ZStack {
Circle()
.stroke(Color.primary.opacity(0.12), lineWidth: 1)
.frame(width: 40, height: 40)
// 指针随朝向旋转，红端指北
VStack(spacing: 0) {
Image(systemName: "arrowtriangle.up.fill")
.font(.system(size: 11, weight: .bold))
.foregroundColor(.red)
Image(systemName: "arrowtriangle.down.fill")
.font(.system(size: 11, weight: .bold))
.foregroundColor(.secondary.opacity(0.7))
}
.rotationEffect(.degrees(-(headingDegrees ?? 0)))
Text("北")
.font(.system(size: 10, weight: .bold))
.foregroundColor(.red)
.offset(y: -26)
}
.frame(height: 44)
Text(headingDegrees.map { "\(headingDirectionText($0)) \(Int($0.rounded()))°"} ?? "指南针")
.font(.system(size: 11, weight: .semibold))
.foregroundColor(.secondary)
}
.padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 7)
.frame(minWidth: 76)
.glassCard(radius: 20)
}
.buttonStyle(PressStyle())
}
}

// MARK: - 测距面板

struct MeasurePanel: View {
var points: [CLLocationCoordinate2D]
var onUndo: () -> Void
var onClear: () -> Void
var onExit: () -> Void

private var segments: [Double] {
guard points.count >= 2 else { return []}
return zip(points, points.dropFirst()).map { a, b in
CLLocation(latitude: a.latitude, longitude: a.longitude)
.distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
}
}
private var total: Double { segments.reduce(0, +)}

var body: some View {
VStack(alignment: .leading, spacing: 10) {
HStack(spacing: 10) {
Image(systemName: "ruler.fill")
.font(.system(size: 16, weight: .bold))
.foregroundColor(.white)
.frame(width: 38, height: 38)
.background(KikoTheme.primaryGradient, in: Circle())
VStack(alignment: .leading, spacing: 1) {
Text(points.isEmpty ? "测距：在地图上点选位置" : "总距离 \(formatDistance(total))")
.font(.system(size: 17, weight: .bold))
.foregroundColor(KikoTheme.ink)
Text(points.count < 2 ? "至少点 2 个点" : "共 \(points.count) 个点 · \(segments.count) 段")
.font(.system(size: 13))
.foregroundColor(.secondary)
}
Spacer()
Button {
haptic()
onExit()
} label: {
Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
.foregroundColor(.secondary)
.frame(width: 30, height: 30)
.background(Color.primary.opacity(0.06), in: Circle())
}
.buttonStyle(PressStyle())
}
if !segments.isEmpty {
ScrollView(.horizontal, showsIndicators: false) {
LazyHStack(spacing: 8) {
ForEach(Array(segments.enumerated()), id: \.offset) { index, distance in
Text("\(index + 1)→\(index + 2) \(formatDistance(distance))")
.font(.system(size: 13, weight: .semibold))
.foregroundColor(KikoTheme.teal)
.padding(.horizontal, 11).padding(.vertical, 6)
.background(KikoTheme.mint.opacity(0.15), in: Capsule())
}
}
}
}
HStack(spacing: 10) {
measureButton(title: "撤销上一点", icon: "arrow.uturn.backward",
enabled:!points.isEmpty, action: onUndo)
measureButton(title: "清空", icon: "trash",
enabled:!points.isEmpty, action: onClear)
measureButton(title: "退出测距", icon: "checkmark",
enabled: true, action: onExit)
}
}
.padding(16)
.glassCard(radius: 28)
}

private func measureButton(title: String, icon: String, enabled: Bool,
action: @escaping () -> Void) -> some View {
Button {
haptic()
action()
} label: {
HStack(spacing: 5) {
Image(systemName: icon).font(.system(size: 14, weight: .semibold))
Text(title).font(.system(size: 14, weight: .semibold))
}
.foregroundColor(enabled ? KikoTheme.ink : .secondary.opacity(0.5))
.frame(maxWidth: .infinity).frame(height: 44)
.background(Color.primary.opacity(0.06),
in: RoundedRectangle(cornerRadius: 15, style: .continuous))
}
.buttonStyle(PressStyle())
.disabled(!enabled)
}
}

// MARK: - 分享

struct ShareSheet: UIViewControllerRepresentable {
var items: [Any]
func makeUIViewController(context: Context) -> UIActivityViewController {
UIActivityViewController(activityItems: items, applicationActivities: nil)
}
func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

func locationShareText(name: String, address: String, coordinate: CLLocationCoordinate2D) -> String {
let lat = String(format: "%.6f", coordinate.latitude)
let lon = String(format: "%.6f", coordinate.longitude)
var lines = [name]
if !address.isEmpty { lines.append(address)}
lines.append("坐标：\(lat), \(lon)")
lines.append("地图：https://maps.apple.com/?ll=\(lat),\(lon)&q=\(name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name)")
return lines.joined(separator: "\n")
}

/// 从粘贴的文本里解析坐标（支持「坐标：22.8, 108.3」、ll=22.8,108.3、纯数字对）
func parseCoordinate(from text: String) -> CLLocationCoordinate2D? {
let pattern = #"(-?\d{1,3}\.\d{4,})\s*[,，]\s*(-?\d{1,3}\.\d{4,})"#
guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil}
let nsText = text as NSString
for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
guard match.numberOfRanges >= 3,
let lat = Double(nsText.substring(with: match.range(at: 1))),
let lon = Double(nsText.substring(with: match.range(at: 2))),
(-90...90).contains(lat), (-180...180).contains(lon),
!(lat == 0 && lon == 0) else { continue}
return CLLocationCoordinate2D(latitude: lat, longitude: lon)
}
return nil
}

// MARK: - 停车记录

struct ParkingSheet: View {
@EnvironmentObject var store: AppStore
@Environment(\.dismiss) private var dismiss
var currentLocation: CLLocation?
var onNavigate: (PlaceItem) -> Void
var onToast: (String) -> Void
@State private var noteDraft = ""
@State private var showClearConfirm = false

var body: some View {
NavigationStack {
ScrollView {
LazyVStack(spacing: 14) {
if let record = store.parkingRecord {
parkingCard(record)
} else {
VStack(alignment: .leading, spacing: 12) {
HStack(spacing: 12) {
Image(systemName: "p.circle.fill")
.font(.system(size: 30))
.foregroundColor(KikoTheme.teal)
VStack(alignment: .leading, spacing: 2) {
Text("记录停车位置").font(.system(size: 17, weight: .bold))
.foregroundColor(KikoTheme.ink)
Text("停好车点一下，回来导航找车")
.font(.system(size: 13)).foregroundColor(.secondary)
}
}
TextField("备注：如 B2 层 C 区 128 号（可不填）", text: $noteDraft)
.font(.system(size: 16))
.padding(.horizontal, 14).frame(height: 50)
.background(Color.primary.opacity(0.06),
in: RoundedRectangle(cornerRadius: 16, style: .continuous))
PrimaryButton(title: "记录当前位置停车", icon: "p.square.fill") {
guard let loc = currentLocation else {
onToast("还没定位到，先开定位")
return
}
store.saveParking(coordinate: loc.coordinate, note: noteDraft)
onToast("已记录停车点")
dismiss()
}
if currentLocation == nil {
Text("当前还没有定位，走到室外或开定位后再记录")
.font(.system(size: 13)).foregroundColor(.orange)
}
}
.padding(18)
.glassCard(radius: 26)
}
}
.padding(.horizontal, 18)
.padding(.top, 14)
.padding(.bottom, 24)
}
.background(LinearGradient(
colors: [Color(red: 0.93, green: 0.98, blue: 0.96), Color(red: 0.95, green: 0.97, blue: 0.99)],
startPoint: .top, endPoint: .bottom).ignoresSafeArea())
.navigationTitle("停车记录")
.navigationBarTitleDisplayMode(.inline)
.toolbar {
ToolbarItem(placement: .cancellationAction) {
Button("关闭") { dismiss()}
}
}
.alert("结束停车？", isPresented: $showClearConfirm) {
Button("取消", role: .cancel) {}
Button("确认结束", role: .destructive) {
store.clearParking()
noteDraft = ""
haptic(.medium)
onToast("停车记录已清除")
}
} message: {
Text("停车点记录会被清除")
}
.onAppear { noteDraft = store.parkingRecord?.note ?? ""}
}
.presentationDetents([.medium, .large])
.presentationDragIndicator(.visible)
}

private func parkingCard(_ record: ParkingRecord) -> some View {
VStack(alignment: .leading, spacing: 14) {
HStack(spacing: 12) {
ZStack {
RoundedRectangle(cornerRadius: 16, style: .continuous)
.fill(KikoTheme.primaryGradient)
.frame(width: 52, height: 52)
Image(systemName: "p.square.fill")
.font(.system(size: 24, weight: .bold))
.foregroundColor(.white)
}
VStack(alignment: .leading, spacing: 2) {
Text("我的停车点").font(.system(size: 18, weight: .bold))
.foregroundColor(KikoTheme.ink)
Text("\(relativeTimeText(record.parkedAt))停的")
.font(.system(size: 13)).foregroundColor(.secondary)
}
Spacer()
}

TimelineView(.periodic(from: Date(), by: 60)) { context in
HStack(spacing: 0) {
parkingStat(value: parkedDurationText(from: record.parkedAt, to: context.date),
label: "已停时长")
parkingStat(value: distanceText(from: currentLocation, to: record.place) ?? "—",
label: "距你")
}
}

HStack(spacing: 10) {
TextField("备注：楼层/车位号", text: $noteDraft)
.font(.system(size: 16))
.padding(.horizontal, 14).frame(height: 48)
.background(Color.primary.opacity(0.06),
in: RoundedRectangle(cornerRadius: 15, style: .continuous))
Button {
haptic()
store.updateParkingNote(noteDraft)
onToast("备注已保存")
} label: {
Text("保存")
.font(.system(size: 15, weight: .semibold))
.foregroundColor(KikoTheme.teal)
.frame(width: 64, height: 48)
.background(KikoTheme.mint.opacity(0.16),
in: RoundedRectangle(cornerRadius: 15, style: .continuous))
}
.buttonStyle(PressStyle())
}

PrimaryButton(title: "导航回停车点", icon: "location.north.fill") {
dismiss()
onNavigate(record.place)
}
Button {
haptic()
showClearConfirm = true
} label: {
Text("结束停车（清除记录）")
.font(.system(size: 15, weight: .semibold))
.foregroundColor(.red.opacity(0.85))
.frame(maxWidth: .infinity).frame(height: 48)
.background(Color.primary.opacity(0.06),
in: RoundedRectangle(cornerRadius: 16, style: .continuous))
}
.buttonStyle(PressStyle())
}
.padding(18)
.glassCard(radius: 26)
}

private func parkingStat(value: String, label: String) -> some View {
VStack(spacing: 3) {
Text(value).font(.system(size: 21, weight: .bold)).foregroundColor(KikoTheme.ink)
Text(label).font(.system(size: 12)).foregroundColor(.secondary)
}
.frame(maxWidth: .infinity)
}

private func parkedDurationText(from start: Date, to end: Date) -> String {
let seconds = max(0, end.timeIntervalSince(start))
if seconds < 3600 { return "\(max(1, Int(seconds / 60))) 分钟"}
let hours = Int(seconds / 3600)
let mins = Int(seconds.truncatingRemainder(dividingBy: 3600) / 60)
return mins > 0 ? "\(hours) 小时 \(mins) 分" : "\(hours) 小时"
}
}

// MARK: - 家人位置（手动分享版，非实时）

struct FamilyLocationSheet: View {
@EnvironmentObject var store: AppStore
@Environment(\.dismiss) private var dismiss
var currentLocation: CLLocation?
var currentCity: String?
var onPick: (PlaceItem) -> Void
var onNavigate: (PlaceItem) -> Void
var onToast: (String) -> Void

@State private var pasteText = ""
@State private var nameDraft = ""
@State private var shareItems: [Any]?
@State private var showShare = false

var body: some View {
NavigationStack {
ScrollView {
LazyVStack(spacing: 14) {
Text("实时共享需要服务器，暂时做不了。这里是手动版：把你的位置发给家人，或粘贴家人发来的位置，在地图上看和导航过去。")
.font(.system(size: 14))
.foregroundColor(.secondary)
.fixedSize(horizontal: false, vertical: true)
.frame(maxWidth: .infinity, alignment: .leading)
.padding(16)
.glassCard(radius: 24)

// 我的位置分享卡
VStack(alignment: .leading, spacing: 12) {
Text("分享我的位置").font(.system(size: 17, weight: .bold))
.foregroundColor(KikoTheme.ink)
if let loc = currentLocation {
Text(myShareText(loc))
.font(.system(size: 14))
.foregroundColor(.secondary)
.fixedSize(horizontal: false, vertical: true)
.padding(12)
.frame(maxWidth: .infinity, alignment: .leading)
.background(Color.primary.opacity(0.05),
in: RoundedRectangle(cornerRadius: 14, style: .continuous))
HStack(spacing: 10) {
Button {
haptic()
UIPasteboard.general.string = myShareText(loc)
onToast("位置已复制，发给家人吧")
} label: {
Label("复制", systemImage: "doc.on.doc")
.font(.system(size: 15, weight: .semibold))
.foregroundColor(KikoTheme.teal)
.frame(maxWidth: .infinity).frame(height: 48)
.background(KikoTheme.mint.opacity(0.16),
in: RoundedRectangle(cornerRadius: 16, style: .continuous))
}
.buttonStyle(PressStyle())
PrimaryButton(title: "分享给家人", icon: "square.and.arrow.up") {
shareItems = [myShareText(loc)]
showShare = true
}
}
} else {
Text("还没有定位，先开定位再分享")
.font(.system(size: 14)).foregroundColor(.orange)
}
}
.padding(18)
.glassCard(radius: 26)

// 粘贴家人位置
VStack(alignment: .leading, spacing: 12) {
Text("添加家人位置").font(.system(size: 17, weight: .bold))
.foregroundColor(KikoTheme.ink)
TextField("家人名字，如 妈妈", text: $nameDraft)
.font(.system(size: 16))
.padding(.horizontal, 14).frame(height: 50)
.background(Color.primary.opacity(0.06),
in: RoundedRectangle(cornerRadius: 16, style: .continuous))
TextField("粘贴家人发来的位置文本（带坐标）", text: $pasteText, axis: .vertical)
.lineLimit(3...5)
.font(.system(size: 15))
.padding(12)
.background(Color.primary.opacity(0.06),
in: RoundedRectangle(cornerRadius: 16, style: .continuous))
HStack(spacing: 10) {
Button {
haptic()
if let pasted = UIPasteboard.general.string { pasteText = pasted}
} label: {
Label("粘贴", systemImage: "doc.on.clipboard")
.font(.system(size: 15, weight: .semibold))
.foregroundColor(KikoTheme.teal)
.frame(maxWidth: .infinity).frame(height: 48)
.background(KikoTheme.mint.opacity(0.16),
in: RoundedRectangle(cornerRadius: 16, style: .continuous))
}
.buttonStyle(PressStyle())
PrimaryButton(title: "保存并查看", icon: "mappin.and.ellipse") {
savePasted()
}
}
}
.padding(18)
.glassCard(radius: 26)

// 家人列表
if store.familyMembers.isEmpty {
Text("还没有保存的家人位置")
.font(.system(size: 15)).foregroundColor(.secondary)
.padding(.vertical, 16)
}
ForEach(store.familyMembers) { member in
HStack(spacing: 12) {
Button {
haptic()
dismiss()
onPick(member.place)
} label: {
HStack(spacing: 12) {
ZStack {
RoundedRectangle(cornerRadius: 15, style: .continuous)
.fill(LinearGradient(colors: [.pink, .orange.opacity(0.85)],
startPoint: .topLeading, endPoint: .bottomTrailing))
.frame(width: 46, height: 46)
Image(systemName: "person.fill")
.foregroundColor(.white).font(.system(size: 19))
}
VStack(alignment: .leading, spacing: 2) {
Text(member.name).font(.system(size: 16, weight: .semibold))
.foregroundColor(KikoTheme.ink).lineLimit(1)
Text("\(relativeTimeText(member.updatedAt))更新 · 手动位置")
.font(.system(size: 12)).foregroundColor(.secondary)
if let dist = distanceText(from: currentLocation, to: member.place) {
Text("距你 \(dist)")
.font(.system(size: 12, weight: .semibold))
.foregroundColor(KikoTheme.blue)
}
}
Spacer()
}
.contentShape(Rectangle())
}
.buttonStyle(PressStyle())
Button {
haptic(.medium)
dismiss()
onNavigate(member.place)
} label: {
Image(systemName: "location.north.fill")
.font(.system(size: 16, weight: .bold)).foregroundColor(.white)
.frame(width: 42, height: 42)
.background(KikoTheme.primaryGradient, in: Circle())
}
.buttonStyle(PressStyle())
Button {
haptic()
store.removeFamilyMember(member)
} label: {
Image(systemName: "trash").foregroundColor(.red.opacity(0.8))
.frame(width: 34, height: 44)
}
.buttonStyle(PressStyle())
}
.padding(.horizontal, 14).padding(.vertical, 12)
.glassCard(radius: 24)
}
}
.padding(.horizontal, 18)
.padding(.top, 14)
.padding(.bottom, 24)
}
.background(LinearGradient(
colors: [Color(red: 0.93, green: 0.98, blue: 0.96), Color(red: 0.95, green: 0.97, blue: 0.99)],
startPoint: .top, endPoint: .bottom).ignoresSafeArea())
.navigationTitle("家人位置")
.navigationBarTitleDisplayMode(.inline)
.toolbar {
ToolbarItem(placement: .cancellationAction) {
Button("关闭") { dismiss()}
}
}
.sheet(isPresented: $showShare) {
if let shareItems { ShareSheet(items: shareItems)}
}
}
.presentationDetents([.medium, .large])
.presentationDragIndicator(.visible)
}

private func myShareText(_ loc: CLLocation) -> String {
locationShareText(name: "我的位置",
address: currentCity.map { "\($0)附近"} ?? "",
coordinate: loc.coordinate)
}

private func savePasted() {
let name = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
guard !name.isEmpty else {
onToast("先填家人名字")
return
}
guard let coordinate = parseCoordinate(from: pasteText) else {
onToast("没解析到坐标，粘贴带坐标的位置文本")
return
}
store.upsertFamilyMember(name: name, coordinate: coordinate, address: "")
onToast("已保存 \(name) 的位置")
pasteText = ""
nameDraft = ""
if let member = store.familyMembers.first(where: { $0.name == name}) {
dismiss()
onPick(member.place)
}
}
}
