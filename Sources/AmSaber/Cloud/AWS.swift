import Foundation

/// AWS through the user's own `aws` CLI (so SSO, profiles and MFA just work).
/// Read-only calls only. Cost Explorer charges per request, so billing is cached.
struct AWS {
    var profile: String
    var regions: [String]

    private func call(_ args: [String], region: String? = nil, timeout: TimeInterval = 30) async throws -> Any {
        var a = args + ["--output", "json", "--profile", profile, "--no-cli-pager"]
        if let region { a += ["--region", region] }
        let path = ["/opt/homebrew/bin/aws", "/usr/local/bin/aws", "/usr/bin/aws"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let path else { throw Failure("The aws command isn't installed. Install it with `brew install awscli`.") }
        let r = await Shell.run(path, a, timeout: timeout)
        if r.timedOut { throw Failure("AWS didn't answer within \(Int(timeout)) seconds.") }
        guard r.status == 0 else {
            let msg = r.err.trimmingCharacters(in: .whitespacesAndNewlines)
            if msg.contains("AccessDenied") || msg.contains("not authorized") {
                throw Failure("The \(profile) profile isn't allowed to call \(args.prefix(2).joined(separator: " ")). Add it to the read-only policy.")
            }
            if msg.contains("could not be found") && msg.contains("profile") { throw Failure("There's no AWS profile named \(profile).") }
            if msg.contains("Token has expired") || msg.contains("SSO") { throw Failure("The AWS session for \(profile) has expired. Run `aws sso login --profile \(profile)`.") }
            throw Failure(msg.split(separator: "\n").last.map(String.init) ?? "aws exited with \(r.status)")
        }
        return try JSONSerialization.jsonObject(with: Data(r.out.utf8))
    }

    struct Failure: LocalizedError { var message: String; init(_ m: String) { message = m }; var errorDescription: String? { message } }

    // MARK: Machines

    /// Every region's Lightsail and EC2 calls run at once: each `aws` call takes a second or two.
    func servers() async throws -> [Server] {
        await withTaskGroup(of: (Int, [Server]).self) { g in
            for (i, region) in regions.enumerated() {
                g.addTask { (i * 2, await lightsail(region)) }
                g.addTask { (i * 2 + 1, await ec2(region)) }
            }
            var parts: [(Int, [Server])] = []
            for await p in g { parts.append(p) }
            return parts.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }
    }

    private func lightsail(_ region: String) async -> [Server] {
        var out: [Server] = []
            if let j = try? await call(["lightsail", "get-instances"], region: region) as? [String: Any],
               let list = j["instances"] as? [[String: Any]] {
                for i in list {
                    guard let ip = i["publicIpAddress"] as? String else { continue }
                    let hw = i["hardware"] as? [String: Any]
                    var s = Server(host: ip, name: i["name"] as? String ?? ip, user: i["username"] as? String)
                    s.provider = .lightsail
                    s.region = region
                    let ram = (hw?["ramSizeInGb"] as? Double).map { String(format: "%g GB", $0) }
                    let cpu = (hw?["cpuCount"] as? Int).map { "\($0) vCPU" }
                    s.plan = [cpu, ram].compactMap { $0 }.joined(separator: ", ")
                    s.sources = ["aws"]
                    out.append(s)
                }
            }
        return out
    }

    private func ec2(_ region: String) async -> [Server] {
        var out: [Server] = []
            if let j = try? await call(["ec2", "describe-instances", "--filters", "Name=instance-state-name,Values=running,stopped,pending"], region: region) as? [String: Any],
               let res = j["Reservations"] as? [[String: Any]] {
                for r in res {
                    for i in (r["Instances"] as? [[String: Any]]) ?? [] {
                        guard let ip = (i["PublicIpAddress"] as? String) ?? (i["PrivateIpAddress"] as? String) else { continue }
                        let tags = (i["Tags"] as? [[String: Any]]) ?? []
                        let name = tags.first { $0["Key"] as? String == "Name" }?["Value"] as? String
                        var s = Server(host: ip, name: name ?? (i["InstanceId"] as? String ?? ip))
                        s.provider = .ec2; s.region = region; s.plan = i["InstanceType"] as? String; s.sources = ["aws"]
                        out.append(s)
                    }
                }
            }
        return out
    }

    // MARK: Billing

    func billing(creditsSince: Date?) async throws -> Billing {
        var b = Billing()
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"; fmt.timeZone = cal.timeZone; fmt.locale = Locale(identifier: "en_US_POSIX")
        let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: now))!
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
        let since = min(cal.date(byAdding: .month, value: -6, to: monthStart)!, creditsSince.map { cal.date(from: cal.dateComponents([.year, .month], from: $0))! } ?? .distantFuture)
        let floor = cal.date(byAdding: .month, value: -13, to: monthStart)! // Cost Explorer keeps ~14 months
        let start = max(since, floor)

        // Months x record type (Usage, Credit, Tax, Refund...): one request gives net, gross and credits
        let j = try await call(["ce", "get-cost-and-usage",
                                "--time-period", "Start=\(fmt.string(from: start)),End=\(fmt.string(from: tomorrow))",
                                "--granularity", "MONTHLY", "--metrics", "UnblendedCost",
                                "--group-by", "Type=DIMENSION,Key=RECORD_TYPE"], region: "us-east-1") as? [String: Any]
        var creditsTotal = 0.0
        for period in (j?["ResultsByTime"] as? [[String: Any]]) ?? [] {
            let tp = period["TimePeriod"] as? [String: String]
            let month = String((tp?["Start"] ?? "").prefix(7))
            var net = 0.0, credit = 0.0
            for g in (period["Groups"] as? [[String: Any]]) ?? [] {
                let key = (g["Keys"] as? [String])?.first ?? ""
                let amt = Double(((g["Metrics"] as? [String: Any])?["UnblendedCost"] as? [String: Any])?["Amount"] as? String ?? "0") ?? 0
                net += amt
                if key == "Credit" { credit += amt }
                if let c = (g["Metrics"] as? [String: Any]).flatMap({ ($0["UnblendedCost"] as? [String: Any])?["Unit"] as? String }) { b.currency = c }
            }
            if let since = creditsSince, let d = fmt.date(from: tp?["Start"] ?? ""), d >= cal.date(from: cal.dateComponents([.year, .month], from: since))! {
                creditsTotal += -credit
            }
            b.months.append(.init(month: month, net: net, gross: net - credit))
        }
        if let cur = b.months.last, cur.month == String(fmt.string(from: monthStart).prefix(7)) {
            b.monthToDate = cur.net
            b.monthToDateGross = cur.gross
            b.creditsThisMonth = cur.gross - cur.net
        }
        b.months = Array(b.months.suffix(7))
        if creditsSince != nil { b.creditsUsedTotal = creditsTotal }

        // Where this month's usage goes (before credits)
        if let s = try? await call(["ce", "get-cost-and-usage",
                                    "--time-period", "Start=\(fmt.string(from: monthStart)),End=\(fmt.string(from: tomorrow))",
                                    "--granularity", "MONTHLY", "--metrics", "UnblendedCost",
                                    "--filter", #"{"Dimensions":{"Key":"RECORD_TYPE","Values":["Usage"]}}"#,
                                    "--group-by", "Type=DIMENSION,Key=SERVICE"], region: "us-east-1") as? [String: Any],
           let groups = ((s["ResultsByTime"] as? [[String: Any]])?.first?["Groups"]) as? [[String: Any]] {
            b.byService = groups.compactMap { g in
                guard let name = (g["Keys"] as? [String])?.first,
                      let a = Double(((g["Metrics"] as? [String: Any])?["UnblendedCost"] as? [String: Any])?["Amount"] as? String ?? "") else { return nil }
                return Billing.ServiceCost(service: name.replacingOccurrences(of: "Amazon ", with: "").replacingOccurrences(of: "AWS ", with: ""), amount: a)
            }.filter { $0.amount >= 0.005 }.sorted { $0.amount > $1.amount }
        }

        // Forecast to the end of the month (AWS refuses when there's too little history)
        let monthEnd = cal.date(byAdding: .month, value: 1, to: monthStart)!
        if tomorrow < monthEnd,
           let f = try? await call(["ce", "get-cost-forecast", "--metric", "UNBLENDED_COST", "--granularity", "MONTHLY",
                                    "--time-period", "Start=\(fmt.string(from: tomorrow)),End=\(fmt.string(from: monthEnd))"], region: "us-east-1") as? [String: Any],
           let amt = (f["Total"] as? [String: Any])?["Amount"] as? String, let rest = Double(amt) {
            b.forecast = (b.monthToDate ?? 0) + rest
        }

        // Budgets
        if let id = try? await call(["sts", "get-caller-identity"]) as? [String: Any], let account = id["Account"] as? String,
           let bj = try? await call(["budgets", "describe-budgets", "--account-id", account], region: "us-east-1") as? [String: Any] {
            b.budgets = ((bj["Budgets"] as? [[String: Any]]) ?? []).compactMap { x in
                guard let name = x["BudgetName"] as? String,
                      let limit = Double(((x["BudgetLimit"] as? [String: Any])?["Amount"] as? String) ?? "") else { return nil }
                let spend = x["CalculatedSpend"] as? [String: Any]
                let actual = Double(((spend?["ActualSpend"] as? [String: Any])?["Amount"] as? String) ?? "") ?? 0
                let fc = Double(((spend?["ForecastedSpend"] as? [String: Any])?["Amount"] as? String) ?? "")
                return Billing.Budget(name: name, limit: limit, actual: actual, forecast: fc)
            }
        }
        b.fetchedAt = Date()
        return b
    }

    static let readOnlyPolicy = """
    {
      "Version": "2012-10-17",
      "Statement": [{
        "Effect": "Allow",
        "Action": [
          "sts:GetCallerIdentity",
          "lightsail:GetInstances", "lightsail:GetInstanceMetricData",
          "ec2:DescribeInstances",
          "ce:GetCostAndUsage", "ce:GetCostForecast",
          "budgets:ViewBudget"
        ],
        "Resource": "*"
      }]
    }
    """
}
