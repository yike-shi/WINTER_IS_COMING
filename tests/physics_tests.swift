@MainActor func runPhysicsTests() {
    _ = NSApplication.shared
    func check(_ condition: Bool, _ label: String) {
        guard condition else { print("FAIL: " + label); exit(1) }
        print("PASS: " + label)
    }
    func makeScene(_ x: CGFloat) -> (SnowScene, SKView) {
        let scene = SnowScene(size: CGSize(width:800,height:600))
        scene.screenFrame = CGRect(x:x,y:0,width:800,height:600)
        let view = SKView(frame:CGRect(x:0,y:0,width:800,height:600))
        view.presentScene(scene)
        if scene.ground == nil { scene.didMove(to:view) }
        return (scene,view)
    }
    @MainActor func makeBall(_ scene: SnowScene, x: CGFloat, y: CGFloat, r: CGFloat = 15) -> Snowball {
        let b = Snowball(body:scene.ballTex!,specks:scene.speckTex!)
        b.x=x; b.y=y; b.r=r; b.layout()
        scene.balls.append(b);scene.depositedSnow.addChild(b.node)
        return b
    }
    func tick(_ scene: SnowScene) { for _ in 0..<120 { scene.stepBalls(1.0/30.0) } }
    let (a,av)=makeScene(0)
    let (b,bv)=makeScene(800)
    defer { withExtendedLifetime((av,bv)) {} }
    a.sceneAtGlobalPoint = { p in b.screenFrame.contains(p) ? b : a }
    b.sceneAtGlobalPoint = a.sceneAtGlobalPoint
    let high=makeBall(a,x:200,y:500)
    a.finishDrop(high,group:[high],thrown:false,velocity:.zero)
    tick(a)
    check(a.balls.isEmpty,"high ball drop shatters")
    let low=makeBall(a,x:200,y:60)
    a.finishDrop(low,group:[low],thrown:false,velocity:.zero)
    tick(a)
    check(a.balls.count==1 && low.pile === a.ground,"low ball drop stays intact")
    a.clearAll()
    let base=makeBall(a,x:200,y:420,r:20)
    let mid=makeBall(a,x:200,y:453,r:16)
    let head=makeBall(a,x:200,y:480,r:12)
    mid.below=base;head.below=mid
    a.makeSnowman([base,mid,head])
    a.finishDrop(base,group:[base,mid,head],thrown:false,velocity:.zero)
    tick(a)
    check(a.balls.isEmpty,"entire snowman shatters on high drop")
    let r=makeBall(a,x:770,y:45,r:15)
    let m=makeBall(a,x:770,y:72,r:13)
    let h=makeBall(a,x:770,y:95,r:10)
    m.below=r;h.below=m
    a.makeSnowman([r,m,h])
    a.beginDrag(h,global:CGPoint(x:770,y:95),now:1)
    a.updateDrag(global:CGPoint(x:1000,y:95),now:2)
    check(a.balls.isEmpty && b.balls.count==3,"entire snowman transfers to other display")
    check(r.node.parent === b.depositedSnow && abs(r.x-200)<1 && h.decor != nil,"destination local coordinates and decoration preserved")
    a.finishDrag(global:CGPoint(x:1000,y:95),now:3)
    tick(b)
    check(b.balls.count==3 && r.pile === b.ground && m.below === r && h.below === m,"low cross-display drop preserves stack")
    b.clearAll()
    let ball=makeBall(b,x:300,y:90)
    b.finishDrop(ball,group:[ball],thrown:true,velocity:CGVector(dx:0,dy:900))
    tick(b)
    check(b.balls.isEmpty,"explicit throw shatters")
    b.clearAll()
    let big = makeBall(b,x:150,y:5,r:3)
    let g = b.ground!
    big.pile = g
    func refill() { for i in 0..<g.count { g.h[i] = g.caps[i]; g.occ[i] = false } }
    for _ in 0..<64 {
        refill(); b.roll(big,on:g,to:650)
        refill(); b.roll(big,on:g,to:150)
    }
    check(big.r > 100,"rolling grows well beyond original 28-point radius")
    check(big.r <= b.maxBallRadius,"growth stays within display dimensions")
    g.clear()
    let radius = big.r
    b.roll(big,on:g,to:650)
    check(abs(big.r-radius)<0.001,"no growth without snow")
    b.clearAll()
    let largeBase=makeBall(b,x:400,y:79,r:80)
    largeBase.pile=g
    let largeMiddle=makeBall(b,x:400,y:208,r:60)
    b.finishDrop(largeMiddle,group:[largeMiddle],thrown:false,velocity:.zero)
    tick(b)
    let largeHead=makeBall(b,x:400,y:300,r:40)
    b.finishDrop(largeHead,group:[largeHead],thrown:false,velocity:.zero)
    tick(b)
    check(largeMiddle.below === largeBase && largeHead.below === largeMiddle && largeHead.decor != nil,"giant snowman stacks and decorates")
    b.beginDrag(largeHead,global:CGPoint(x:1200,y:largeHead.y),now:10)
    b.updateDrag(global:CGPoint(x:400,y:largeHead.y),now:12)
    check(b.balls.isEmpty && a.balls.count==3 && largeBase.node.parent === a.depositedSnow,"giant snowman crosses displays")
    b.finishDrag(global:CGPoint(x:400,y:largeHead.y),now:13)
    tick(a)
    check(a.balls.count==3 && largeBase.pile === a.ground,"giant snowman survives gentle drop")
    a.clearAll()
    let saved = makeBall(a,x:300,y:25,r:25)
    saved.pile = a.ground
    let ground = a.ground!
    ground.h[20] = 10
    let original = ground.h
    a.spawnClump(at: CGPoint(x: 300,y:500),vel:.zero,sourceID:-3)
    a.setSnowfall(false)
    check(a.flakes.allSatisfy { $0.isClump },"snowfall stops immediately without clearing debris")
    check(a.balls.count==1 && ground.h==original && !a.depositedSnow.isHidden,"snowfall toggle preserves snowball and piles")
    a.spawnFlake()
    a.stepFlakes(1.0/30.0)
    check(a.flakes.allSatisfy { $0.isClump },"snowfall stays stopped")
    a.setDepositsVisible(false)
    check(a.depositedSnow.isHidden && a.balls.count==1 && a.ballAt(CGPoint(x:300,y:25))==nil,"hidden deposits preserved and click-through")
    a.setSnowfall(true)
    a.stepFlakes(1.0/30.0)
    check(a.flakes.contains { !$0.isClump } && a.depositedSnow.isHidden,"snowfall can run independently")
    a.setDepositsVisible(true)
    check(!a.depositedSnow.isHidden && a.balls.count==1,"deposits reappear intact")
    a.setSnowfall(false)
    a.clearAll()
    check(a.balls.isEmpty && ground.total==0 && !a.snowfallEnabled,"clear only accumulated snow")
    check(Cfg.ballGrowthEfficiency==0.6,"growth coefficient reduced")
    print("All physics and independent layer tests passed")
}
MainActor.assumeIsolated { runPhysicsTests() }
