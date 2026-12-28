import Foundation

@testable import DiveKit

// MARK: Google Maps and Google Earth are opened and read by their address
@MainActor func mapViewsChecks() {
    let earth = URL(string: "https://earth.google.com/web/search/Mont+Blanc/@45.8326,6.8652,4700a,15000d,35y,90h,65t,0r/data=CgRCAggB")!
    let maps = URL(string: "https://www.google.com/maps/@48.8584,2.2945,4822m/data=!3m1!1e3?entry=ttu&g_ep=abc")!
    check(
        Agent.addressNote(earth) == "Full address of this page: https://earth.google.com/web/search/Mont+Blanc/@45.8326,6.8652,4700a,15000d,35y,90h,65t,0r",
        "the view of Google Earth is given in numbers")
    check(MapView.address(maps) == "https://www.google.com/maps/@48.8584,2.2945,4822m", "so is the one of Google Maps, without what only the site reads")
    check(MapView.address(URL(string: "https://www.google.com/maps")!) == nil, "an address without a view says nothing")
    for other in ["https://www.google.com/search?q=maps", "https://example.com/maps/@1,2,3z", "https://google.com.evil.net/maps/@1,2,3z"] {
        check(MapView.site(URL(string: other)) == nil, "not a map of Google: \(other)")
    }
    check(MapView.site(URL(string: "https://maps.google.fr/?q=Lyon")) == .maps, "Google Maps in another country")

    check(MapView.replaces(earth, with: "https://earth.google.com/web/@45.8,6.8,4700a,15000d,35y,180h,65t,0r"), "another view of Google Earth takes its tab")
    check(!MapView.replaces(earth, with: maps.absoluteString) && !MapView.replaces(maps, with: "https://en.wikipedia.org/wiki/Paris"), "another site does not")
    check(!MapView.replaces(nil, with: maps.absoluteString), "nor does a map when no map is in front")

    func notes(_ request: String) -> String { Agent.hints(for: request).joined() }
    for request in ["Show me Lyon on Google Maps", "Show me the Louvre in Street View", "Donne-moi l’itinéraire de Lyon à Nice"] {
        check(notes(request).contains("maps/dir/?api=1") && !notes(request).contains("earth.google.com"), "the addresses of Google Maps: \(request)")
    }
    for request in [
        "Show me Mount Fuji on Google Earth", "Montre-moi le Cervin sur Google Earth", "Look straight down" + MapView.words("Google Earth - Google Chrome"),
    ] {
        check(notes(request).contains("earth.google.com/web/@") && !notes(request).contains("maps/dir/"), "the addresses of Google Earth: \(request)")
    }
    for request in ["Get directions on OpenStreetMap", "Look straight down", "What on earth is this page about?"] {
        check(!notes(request).contains("api=1") && !notes(request).contains("earth.google.com"), "no address of a map: \(request)")
    }
    check(notes("Mets un repère sur chaque musée dans Google Earth").contains("Local KML file"), "how to make a map with pins")
    check(!notes("Show me Rome on Google Earth").contains("KML"), "only when pins are asked for")
    let tools = HoloTools.schemas(for: "Get closer" + MapView.words("Google Earth")).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
    check(tools.contains("zoom"), "Google Earth in front brings the zoom")
}
