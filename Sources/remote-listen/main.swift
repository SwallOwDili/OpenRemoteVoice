// 最小订阅示例：另一个进程接收遥控器 App 发出的事件。不需要任何权限。
// 用法: swift run remote-listen   （或直接运行 .build/release/remote-listen）
import Foundation
import RemoteKit

setvbuf(stdout, nil, _IOLBF, 0)
let sub = RemoteSubscriber()
sub.onTalkBegan = { print("开始说话") }
sub.onTalkEnded = { seconds, reason in print(String(format: "结束说话（%.2f 秒，%@）", seconds, reason)) }
sub.onKey = { name, down in print("\(down ? "按下" : "松开") \(name)") }
sub.onConnection = { print($0 ? "遥控器已连接" : "遥控器已断开") }
sub.onSpeech = { print("识别结果：\($0)") }
sub.start()
print("正在等待遥控器事件，Ctrl-C 退出")
RunLoop.main.run()
