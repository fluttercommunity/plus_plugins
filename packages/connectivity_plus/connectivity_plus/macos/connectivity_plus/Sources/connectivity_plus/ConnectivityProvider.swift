import Foundation

public enum ConnectivityType {
  case none
  case wiredEthernet
  case wifi
  case cellular
  case satellite
  case other
}

public protocol ConnectivityProvider: AnyObject {
  typealias ConnectivityUpdateHandler = ([ConnectivityType]) -> Void
  
  var currentConnectivityTypes: [ConnectivityType] { get }
  
  var connectivityUpdateHandler: ConnectivityUpdateHandler? { get set }
  
  func start()
  
  func stop()
}
