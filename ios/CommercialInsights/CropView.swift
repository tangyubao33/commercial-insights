import SwiftUI
import UIKit

struct CropView: View {
    @Environment(\.dismiss) private var dismiss
    let image:UIImage
    let completion:(UIImage)->Void
    @State private var rect=CGRect(x:0,y:0,width:1,height:1)
    @State private var start:CGRect?
    @State private var error:String?
    private let edges=[("tl",0.0,0.0),("tr",1.0,0.0),("bl",0.0,1.0),("br",1.0,1.0),("t",0.5,0.0),("b",0.5,1.0),("l",0.0,0.5),("r",1.0,0.5)]
    var body:some View {
        NavigationStack {
            GeometryReader {geo in
                let scale=min((geo.size.width-32)/image.size.width,(geo.size.height-24)/image.size.height)
                let size=CGSize(width:max(1,image.size.width*scale),height:max(1,image.size.height*scale))
                let area=CGRect(x:rect.minX*size.width,y:rect.minY*size.height,width:rect.width*size.width,height:rect.height*size.height)
                ZStack(alignment:.topLeading){
                    Image(uiImage:image).resizable().frame(width:size.width,height:size.height)
                    Path { path in path.addRect(CGRect(origin:.zero,size:size));path.addRect(area) }.fill(.black.opacity(0.58),style:FillStyle(eoFill:true)).allowsHitTesting(false)
                    Rectangle().strokeBorder(.white,lineWidth:2).frame(width:area.width,height:area.height).position(x:area.midX,y:area.midY).background(alignment:.topLeading){Color.clear}
                    Rectangle().fill(.clear).contentShape(Rectangle()).frame(width:area.width,height:area.height).position(x:area.midX,y:area.midY).gesture(drag("move",size))
                    ForEach(edges,id:\.0){edge in
                        RoundedRectangle(cornerRadius:4).fill(.white).frame(width:edge.0.count == 2 ? 18 : 25,height:edge.0.count == 2 ? 18 : 12).shadow(radius:1)
                            .frame(width:44,height:44).contentShape(Rectangle())
                            .position(x:area.minX+area.width*edge.1,y:area.minY+area.height*edge.2)
                            .gesture(drag(edge.0,size))
                            .accessibilityLabel("调整裁剪边界")
                    }
                }.frame(width:size.width,height:size.height).frame(maxWidth:.infinity,maxHeight:.infinity).coordinateSpace(name:"crop")
            }.background(Color(white:0.09))
            .safeAreaInset(edge:.bottom) {
                VStack(spacing:10){
                    if let error {Text(error).foregroundStyle(.red).font(.caption)}
                    Text("拖动边框，保留商品标题和价格").foregroundStyle(.secondary).font(.caption)
                    HStack(spacing:12){
                        Button("重置"){rect=CGRect(x:0,y:0,width:1,height:1)}.padding(12)
                        Button("使用整图"){completion(image);dismiss()}.padding(12)
                        Button(action:apply){Text("裁剪并识别").modifier(PrimaryButton())}
                    }
                }.padding(16).background(.white)
            }
            .navigationTitle("裁剪截图").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}}
        }
    }
    private func drag(_ edge:String,_ size:CGSize)->some Gesture {
        DragGesture(minimumDistance:1,coordinateSpace:.named("crop")).onChanged {value in
            if start==nil {start=rect}
            guard let start else{return}
            let dx=value.translation.width/size.width,dy=value.translation.height/size.height
            let wmin=min(0.35,40/size.width),hmin=min(0.35,40/size.height)
            var l=start.minX,r=start.maxX,t=start.minY,b=start.maxY
            func clamp(_ a:CGFloat,_ lo:CGFloat,_ hi:CGFloat)->CGFloat {max(lo,min(hi,a))}
            if edge=="move" {l=clamp(l+dx,0,1-start.width);t=clamp(t+dy,0,1-start.height);rect=CGRect(x:l,y:t,width:start.width,height:start.height);return}
            if edge.contains("l"){l=clamp(l+dx,0,r-wmin)}
            if edge.contains("r"){r=clamp(r+dx,l+wmin,1)}
            if edge.contains("t"){t=clamp(t+dy,0,b-hmin)}
            if edge.contains("b"){b=clamp(b+dy,t+hmin,1)}
            rect=CGRect(x:l,y:t,width:r-l,height:b-t)
        }.onEnded{_ in start=nil}
    }
    private func apply() {
        guard let cg=image.cgImage else {error="无法读取图片";return}
        let w=CGFloat(cg.width),h=CGFloat(cg.height)
        let pixels=CGRect(x:rect.minX*w,y:rect.minY*h,width:rect.width*w,height:rect.height*h).integral.intersection(CGRect(x:0,y:0,width:w,height:h))
        guard let cropped=cg.cropping(to:pixels) else {error="裁剪失败，请重试";return}
        completion(UIImage(cgImage:cropped,scale:1,orientation:.up));dismiss()
    }
}
