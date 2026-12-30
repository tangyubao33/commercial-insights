import SwiftUI
import PhotosUI
import UIKit

@main struct CommercialInsightsApp: App {
    @StateObject private var store = CaptureStore()
    var body: some Scene {
        WindowGroup { HomeView().environmentObject(store).tint(.primary).preferredColorScheme(.light) }
    }
}

private let canvas = Color(white:0.965)
private let ink = Color(white:0.08)
private let fieldBorder = Color(white:0.88)

struct PrimaryButton: ViewModifier {
    func body(content: Content) -> some View { content.font(.system(size:16,weight:.semibold)).frame(maxWidth:.infinity).padding(.vertical,16).foregroundStyle(.white).background(ink,in:RoundedRectangle(cornerRadius:14)) }
}

struct HomeView: View {
    @EnvironmentObject var store: CaptureStore
    @State private var compose=false
    @State private var settings=false
    @State private var exporting=false
    @State private var export=RecordExport(records:[])
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:22) {
                    Button {compose=true} label: {
                        HStack(spacing:14) {
                            Image(systemName:"plus").font(.system(size:23,weight:.medium)).frame(width:48,height:48).background(.white.opacity(0.12),in:RoundedRectangle(cornerRadius:12))
                            VStack(alignment:.leading,spacing:3) {
                                Text("新建需求").font(.system(size:20,weight:.semibold))
                                Text("文字或商品截图").font(.system(size:13)).foregroundStyle(.white.opacity(0.55))
                            }
                            Spacer(); Image(systemName:"arrow.up.right").font(.system(size:16,weight:.medium))
                        }.foregroundStyle(.white).padding(17).background(ink,in:RoundedRectangle(cornerRadius:18))
                    }.buttonStyle(.plain)
                    HStack {
                        Text("最近记录").font(.headline)
                        Text("\(store.records.count)").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if store.configured { Button {Task{await store.sync()}} label:{if store.syncing {ProgressView()}else{Image(systemName:"arrow.clockwise")}}.disabled(store.syncing) }
                        Button {export=RecordExport(records:store.records.map(\.record));exporting=true} label:{Image(systemName:"square.and.arrow.up")}.disabled(store.records.isEmpty)
                        .accessibilityLabel("导出记录库")
                    }
                    if store.records.isEmpty {
                        VStack(spacing:12) {
                            Image(systemName:"tray").font(.system(size:30,weight:.light)).foregroundStyle(.secondary)
                            Text("还没有记录").font(.subheadline.weight(.medium))
                            Text("发现值得研究的需求，随手记下。").font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity).padding(.vertical,50).background(.white,in:RoundedRectangle(cornerRadius:16))
                    } else {
                        LazyVStack(spacing:9) {
                            ForEach(store.records) {item in
                                NavigationLink {RecordDetail(item:item)} label:{RecordRow(item:item,endpoint:store.config.key)}.buttonStyle(.plain)
                            }
                        }
                    }
                    HStack(spacing:6) {
                        Image(systemName:store.configured ? "icloud" : "iphone")
                        Text(store.configured ? (store.pending == 0 ? "全部已同步" : "\(store.pending) 条待同步") : "本机记录 · 尚未连接私有云")
                        Spacer()
                        Button("连接设置"){settings=true}.font(.caption.weight(.medium))
                    }.font(.caption).foregroundStyle(.secondary)
                }.padding(20)
            }.background(canvas)
            .navigationTitle("商业洞察").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.topBarTrailing){Button {settings=true} label:{Image(systemName:"gearshape").font(.system(size:19))}.accessibilityLabel("同步设置")}}
            .sheet(isPresented:$compose){CaptureForm().environmentObject(store)}
            .sheet(isPresented:$settings){CloudSettings().environmentObject(store)}
            .fileExporter(isPresented:$exporting,document:export,contentType:.json,defaultFilename:"商业洞察-记录库"){result in if case .failure(let error)=result {store.message=error.localizedDescription}}
            .alert("商业洞察",isPresented:Binding(get:{store.message != nil},set:{if !$0 {store.message=nil}})){Button("好"){store.message=nil}} message:{Text(store.message ?? "")}
            .task { if store.configured { await store.sync() } }
        }
    }
}

struct RecordRow: View {
    var item: LocalCapture
    var endpoint: String
    var body: some View {
        HStack(spacing:12) {
            if let value=item.record.products.first?.image, let image=decodeImage(value) {
                Image(uiImage:image).resizable().scaledToFill().frame(width:56,height:56).clipShape(RoundedRectangle(cornerRadius:9))
            } else { Image(systemName:"text.alignleft").font(.system(size:21,weight:.light)).foregroundStyle(.secondary).frame(width:56,height:56).background(canvas,in:RoundedRectangle(cornerRadius:9)) }
            VStack(alignment:.leading,spacing:5) {
                Text(item.record.title).font(.system(size:16,weight:.semibold)).lineLimit(2).foregroundStyle(ink)
                HStack(spacing:7) {
                    Text(item.record.market).font(.caption).padding(.horizontal,7).padding(.vertical,3).background(canvas,in:Capsule())
                    if let product=item.record.products.first,!product.price.isEmpty {Text(product.price+" "+product.currency).font(.caption).foregroundStyle(.secondary)}
                }
                Text(item.syncedEndpoint==endpoint ? "已同步" : "本机已保存").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer();Image(systemName:"chevron.right").font(.caption).foregroundStyle(.tertiary)
        }.padding(12).background(.white,in:RoundedRectangle(cornerRadius:14))
    }
}
func decodeImage(_ data:String) -> UIImage? {
    guard let comma=data.firstIndex(of:","),let bytes=Data(base64Encoded:String(data[data.index(after:comma)...])) else {return nil}
    return UIImage(data:bytes)
}
struct RecordDetail: View {
    var item: LocalCapture
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:15) {
                Text(item.record.title).font(.title2.weight(.semibold))
                Text(item.record.market+" · "+String(item.record.created_at.prefix(10))).font(.caption).foregroundStyle(.secondary)
                if !item.record.raw.isEmpty {Text(item.record.raw)}
                if let p=item.record.products.first {
                    if let img=decodeImage(p.image){Image(uiImage:img).resizable().scaledToFit().frame(maxWidth:.infinity).clipShape(RoundedRectangle(cornerRadius:12))}
                    Text(p.name).font(.headline)
                    Text([p.platform,p.kind,p.price,p.currency].filter{!$0.isEmpty}.joined(separator:" · ")).font(.subheadline)
                    if !p.keywords.isEmpty {Text(p.keywords).font(.caption).foregroundStyle(.secondary)}
                }
            }.padding(20)
        }.navigationTitle("需求记录").navigationBarTitleDisplayMode(.inline)
    }
}

struct CaptureForm: View {
    @EnvironmentObject var store:CaptureStore
    @Environment(\.dismiss) var dismiss
    @State private var picked:PhotosPickerItem?
    @State private var original:UIImage?
    @State private var image:UIImage?
    @State private var title=""
    @State private var raw=""
    @State private var market="待判断"
    @State private var region=""
    @State private var product=CaptureProduct()
    @State private var candidates:[PriceCandidate]=[]
    @State private var processing=false
    @State private var crop=false
    @State private var error:String?
    @State private var extras=false
    @State private var token=UUID()
    @State private var lastAutoTitle=""
    @State private var lastAutoMarket="待判断"
    @State private var discard=false
    let platforms=["待确认","亚马逊","小红书","淘宝","1688","天猫","京东","拼多多","抖音","其他"]
    let currencies=["待确认","CNY","USD","JPY","EUR","GBP","CAD","AUD","HKD","其他"]
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    VStack(alignment:.leading,spacing:10) {
                        Text("商品截图").font(.subheadline.weight(.semibold))
                        PhotosPicker(selection:$picked,matching:.images) {
                            if let image {
                                HStack(spacing:12) {
                                    Image(uiImage:image).resizable().scaledToFill().frame(width:76,height:76).clipped().clipShape(RoundedRectangle(cornerRadius:9))
                                    VStack(alignment:.leading,spacing:4){Text("截图已添加").font(.subheadline.weight(.medium));Text("点击更换").font(.caption).foregroundStyle(.secondary)}
                                    Spacer();Image(systemName:"photo.on.rectangle").font(.title3)
                                }.padding(12).frame(maxWidth:.infinity).background(.white,in:RoundedRectangle(cornerRadius:12))
                            } else {
                                VStack(spacing:9){Image(systemName:"photo.badge.plus").font(.system(size:30,weight:.light));Text("选择截图").font(.subheadline.weight(.medium))}
                                    .frame(maxWidth:.infinity,minHeight:116).background(.white,in:RoundedRectangle(cornerRadius:14)).overlay(RoundedRectangle(cornerRadius:14).strokeBorder(fieldBorder,style:StrokeStyle(lineWidth:1,dash:[5,4])))
                            }
                        }.buttonStyle(.plain).disabled(processing)
                        if processing {HStack(spacing:8){ProgressView();Text("正在本机识别…").font(.caption).foregroundStyle(.secondary)}}
                        if image != nil {
                            HStack(spacing:16) {
                                Button("裁剪"){crop=true}.disabled(processing)
                                Button("重新识别"){if let image {recognize(image)}}.disabled(processing)
                                Spacer()
                                Button("移除"){token=UUID();processing=false;image=nil;original=nil;picked=nil;product=CaptureProduct();candidates=[];if title==lastAutoTitle {title=""};if market==lastAutoMarket {market="待判断"};region=""}.foregroundStyle(.secondary)
                            }.font(.caption.weight(.medium))
                        }
                    }
                    if let error {Text(error).font(.caption).foregroundStyle(.red)}
                    FieldLabel("需求标题"){TextField("输入需求，或从截图提取",text:$title).textInputAutocapitalization(.sentences)}
                    VStack(alignment:.leading,spacing:8) {
                        Text("目标市场").font(.subheadline.weight(.semibold))
                        HStack(spacing:7){ForEach(["国内","国外","待判断"],id:\.self){value in Button{market=value; if value != "国外" {region=""}}label:{Text(value).font(.subheadline.weight(.medium)).frame(maxWidth:.infinity).padding(.vertical,13).foregroundStyle(market==value ? Color.white : ink).background(market==value ? ink : .white,in:RoundedRectangle(cornerRadius:10))}.buttonStyle(.plain)}}
                    }
                    if image != nil {
                        VStack(alignment:.leading,spacing:13) {
                            HStack {Text("商品信息").font(.headline);Spacer();if !processing {Text("可修改").font(.caption).foregroundStyle(.secondary)}}
                            FieldLabel("商品名称"){TextField("商品名称",text:$product.name)}
                            FieldLabel("关键词"){TextField("关键词",text:$product.keywords)}
                            HStack(alignment:.top,spacing:10) {
                                FieldLabel("来源平台"){Picker("来源平台",selection:$product.platform){ForEach(platforms,id:\.self){Text($0).tag($0)}}.labelsHidden().frame(maxWidth:.infinity,alignment:.leading)}
                                FieldLabel("价格类型"){Picker("价格类型",selection:$product.kind){ForEach(["终端售价","进货价"],id:\.self){Text($0).tag($0)}}.labelsHidden().frame(maxWidth:.infinity,alignment:.leading)}
                            }
                            HStack(alignment:.top,spacing:10){
                                FieldLabel("价格 / 区间"){TextField("例如 29.99",text:$product.price).keyboardType(.numbersAndPunctuation)}
                                FieldLabel("币种"){Picker("币种",selection:$product.currency){ForEach(currencies,id:\.self){Text($0).tag($0)}}.labelsHidden().frame(maxWidth:.infinity,alignment:.leading)}
                            }
                            if candidates.count>1 {ScrollView(.horizontal,showsIndicators:false){HStack{ForEach(candidates){p in Button{product.price=p.price;product.currency=p.currency}label:{Text(p.label+" "+p.currency).font(.caption).padding(9).background(canvas,in:Capsule())}}}}}
                            DisclosureGroup("其他信息",isExpanded:$extras) {
                                FieldLabel("起订量"){TextField("选填",text:$product.moq)}
                                FieldLabel("商品链接"){TextField("选填",text:$product.url).textInputAutocapitalization(.never).keyboardType(.URL)}
                                FieldLabel("识别原文"){TextEditor(text:$product.ocr).frame(minHeight:85)}
                            }.font(.subheadline)
                        }
                    }
                    FieldLabel("原始信号（选填）"){TextField("观察、原话或场景",text:$raw,axis:.vertical).lineLimit(3...5)}
                }.padding(20)
            }.background(canvas)
            .navigationTitle("新建需求").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.cancellationAction){Button("取消"){if title.isEmpty && raw.isEmpty && image==nil {dismiss()}else{discard=true}}}}
            .safeAreaInset(edge:.bottom){Button(action:save){Text("保存需求").modifier(PrimaryButton())}.buttonStyle(.plain).disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && image==nil).opacity(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && image==nil ? 0.45 : 1).padding(.horizontal,20).padding(.top,10).padding(.bottom,8).background(.white)}
            .onChange(of:picked){_,new in guard let new else{return};let request=UUID();token=request;processing=true;error=nil;Task {do {guard let data=try await new.loadTransferable(type:Data.self) else{throw CaptureError.message("无法读取图片")};let prepared=try ScreenshotRecognition.prepare(data);guard token==request else{return};original=prepared;image=prepared;product=CaptureProduct();candidates=[];recognize(prepared)}catch{if token==request {processing=false;self.error=error.localizedDescription}}}}
            .onChange(of:product.platform){_,value in if value=="1688" {product.kind="进货价"}}
            .sheet(isPresented:$crop){if let original {CropView(image:original){cropped in image=cropped;recognize(cropped)}}}
            .confirmationDialog("放弃未保存的需求？",isPresented:$discard,titleVisibility:.visible){Button("放弃记录",role:.destructive){dismiss()};Button("继续填写",role:.cancel){}}
            .interactiveDismissDisabled(!title.isEmpty || image != nil || !raw.isEmpty)
        }
    }
    private func recognize(_ input: UIImage) {
        let request=UUID();token=request;processing=true;error=nil
        let priorProduct=product, priorTitle=title, priorMarket=market
        Task {
            do {
                let raw=try await ScreenshotRecognition.text(input)
                guard token==request else{return}
                let result=ScreenshotRecognition.extract(raw)
                // Keep any values that the user changed while the request was running.
                if product==priorProduct {
                    product=result.product
                    if !priorProduct.name.isEmpty && priorProduct.name != lastAutoTitle {product.name=priorProduct.name}
                    if !priorProduct.price.isEmpty {product.price=priorProduct.price;product.currency=priorProduct.currency}
                } else { product.ocr=result.product.ocr }
                candidates=result.candidates
                if title==priorTitle && (title.isEmpty || title==lastAutoTitle) {title=product.name;lastAutoTitle=title}
                if market==priorMarket && (market=="待判断" || market==lastAutoMarket) {market=result.market;lastAutoMarket=market;region=result.region}
                if raw.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {error="未识别到文字，可以手动填写。"}
            } catch {if token==request {self.error="识别未完成，可手动填写。"+error.localizedDescription}}
            if token==request {processing=false}
        }
    }
    private func save() {
        do {
            var evidence:CaptureProduct?
            if let image {product.image=try ScreenshotRecognition.jpeg(image);evidence=product}
            let trimmed=title.trimmingCharacters(in:.whitespacesAndNewlines)
            let name=trimmed.isEmpty ? (product.name.isEmpty ? "商品截图 · "+Date.now.formatted(date:.abbreviated,time:.omitted) : product.name) : trimmed
            try store.save(.new(title:name,market:market,raw:raw,product:evidence,region:region))
            token=UUID();dismiss()
        }catch{self.error=error.localizedDescription}
    }
}
struct FieldLabel<Content:View>: View {
    let title:String
    @ViewBuilder var content:()->Content
    init(_ title:String,@ViewBuilder content:@escaping ()->Content){self.title=title;self.content=content}
    var body:some View {VStack(alignment:.leading,spacing:7){Text(title).font(.subheadline.weight(.medium));content().padding(12).frame(maxWidth:.infinity,alignment:.leading).background(.white,in:RoundedRectangle(cornerRadius:10)).overlay(RoundedRectangle(cornerRadius:10).strokeBorder(fieldBorder))}}
}

struct CloudSettings:View {
    @EnvironmentObject var store:CaptureStore
    @Environment(\.dismiss) var dismiss
    @State private var config=CloudConfiguration()
    @State private var password=""
    @State private var checking=false
    @State private var error:String?
    var body:some View {
        NavigationStack {
            ScrollView {VStack(alignment:.leading,spacing:16){
                Text("未部署云服务时，可先在本机记录并导出 JSON，在网页中导入。").font(.subheadline).foregroundStyle(.secondary)
                FieldLabel("私有服务地址"){TextField("https://…up.railway.app",text:$config.endpoint).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()}
                FieldLabel("账号"){TextField("insights",text:$config.username).textInputAutocapitalization(.never).autocorrectionDisabled()}
                FieldLabel("密码"){SecureField("私有服务密码",text:$password)}
                if let error {Text(error).foregroundStyle(.red).font(.caption)}
                Button {checking=true;error=nil;Task {do{try await store.connect(config,password:password);dismiss();await store.sync()}catch{self.error=error.localizedDescription};checking=false}} label:{Text(checking ? "正在验证…" : "验证并连接").modifier(PrimaryButton())}.disabled(checking || password.isEmpty || config.endpoint.isEmpty)
                Text("密码仅保存在设备钥匙串。连接成功后，才会同步本机待上传记录。").font(.caption).foregroundStyle(.secondary)
            }.padding(20)}.background(canvas).navigationTitle("同步设置").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}}
            .onAppear{config=store.config}
        }
    }
}
