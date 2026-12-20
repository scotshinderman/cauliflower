#import "SeedRun.hpp"

@implementation SeedRun {
    NSString *_seed,*_work;
    NSFileHandle* _log;
    NSTask* _task;
    NSUInteger _step;
    BOOL _cancelled;
}
+(NSString*)study{return [@"~/Downloads/Cahokia-study/Billowy" stringByExpandingTildeInPath];}
+(NSString*)rootForSeed:(NSString*)seed{
    return [[self study] stringByAppendingPathComponent:[NSString stringWithFormat:@"seeded/%@/Billowy",seed]];
}
+(BOOL)ready:(NSString*)seed{
    NSString* root=[self rootForSeed:seed];
    for(NSString* node in @[@"billowy2",@"billowy3",@"profile3",@"cloudclip1",@"cloudclip2",@"body",
                           @"volumenoisefog1",@"cloudwispynoise1",@"volumewrangle2",@"vdbcombine4",@"HERO_CLOUD"]){
        NSString* folder=[@[@"billowy2",@"billowy3",@"profile3"] containsObject:node]?@"corrected-chain":@"hero";
        NSString* path=[root stringByAppendingPathComponent:[NSString stringWithFormat:@"%@/chain/%@.vdb",folder,node]];
        if(![NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileSize)return NO;
    }
    return YES;
}
+(NSString*)defaultSeed{
    NSString* last=[NSUserDefaults.standardUserDefaults stringForKey:@"BillowySeed"];
    return last && [self ready:last]?last:@"42";
}
-(BOOL)running{return _seed!=nil;}
-(void)start:(NSString*)seed{
    if(_seed)return;
    if([SeedRun ready:seed]){self.finished(seed,nil);return;}
    NSFileManager* fm=NSFileManager.defaultManager;
    NSString* parent=[[SeedRun study] stringByAppendingPathComponent:@"seeded"];
    NSString* input=[[SeedRun study] stringByAppendingPathComponent:@"corrected-chain/chain/profile1.vdb"];
    NSError* err=nil;
    if(![fm isReadableFileAtPath:input]){self.finished(nil,@"Missing profile1.vdb");return;}
    if([fm fileExistsAtPath:[parent stringByAppendingPathComponent:seed]]){
        self.finished(nil,@"Incomplete seed folder. Choose another seed.");return;
    }
    if(![fm createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:&err]){
        self.finished(nil,err.localizedDescription);return;
    }
    // Publish a complete folder by rename. Cancel never touches existing runs.
    _work=[parent stringByAppendingPathComponent:[@".building-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    _seed=seed;_step=0;_cancelled=NO;
    [self next];
}
-(void)finish:(NSString*)error{
    [_log closeFile];_log=nil;
    NSString* seed=_seed;
    _task=nil;_seed=nil;
    if(error && _work)[NSFileManager.defaultManager removeItemAtPath:_work error:nil];
    _work=nil;
    self.finished(error?nil:seed,error);
}
-(void)cancel{
    if(!_seed)return;
    _cancelled=YES;
    if(_task.running)[_task terminate];
}
-(void)next{
    NSString* root=[_work stringByAppendingPathComponent:@"Billowy"];
    NSString* chain=[root stringByAppendingPathComponent:@"corrected-chain/chain"];
    NSString* hero=[root stringByAppendingPathComponent:@"hero/chain"];
    auto fm=NSFileManager.defaultManager;
    NSError* error=nil;
    if(_step==1){
        if(![fm createDirectoryAtPath:chain withIntermediateDirectories:YES attributes:nil error:&error]){
            [self finish:error.localizedDescription];return;
        }
        NSString* path=[_work stringByAppendingPathComponent:@"progress.log"];
        [fm createFileAtPath:path contents:nil attributes:nil];
        _log=[NSFileHandle fileHandleForWritingAtPath:path];
    }
    NSArray* labels=@[@"Noise tables",@"Large lobes",@"Fine detail",@"Density profile",@"Base and body",@"Wisps",@"Composite"];
    if(_step==labels.count){
        NSString* dest=[SeedRun rootForSeed:_seed].stringByDeletingLastPathComponent;
        if(![fm moveItemAtPath:_work toPath:dest error:&error]){[self finish:error.localizedDescription];return;}
        [self finish:nil];return;
    }
    NSString* exe;
    NSArray* args;
    if(!_step){
        exe=@"seed_noise";args=@[_seed,_work];
    }else if(_step<=3){
        NSArray* stages=@[@"profile1",@"billowy2",@"billowy3",@"profile3"];
        NSString* src=_step==1?[[SeedRun study] stringByAppendingPathComponent:@"corrected-chain/chain"]:chain;
        exe=@"billowy_run";
        args=@[stages[_step],[src stringByAppendingPathComponent:[stages[_step-1] stringByAppendingPathExtension:@"vdb"]],
               [chain stringByAppendingPathComponent:[stages[_step] stringByAppendingPathExtension:@"vdb"]]];
    }else{
        exe=@"billowy_hero";args=@[@[@"clips",@"wisps",@"finish"][_step-4],root,hero];
    }
    _task=[NSTask new];
    _task.executableURL=[NSBundle.mainBundle URLForAuxiliaryExecutable:exe];
    if(!_task.executableURL){[self finish:[@"Missing helper " stringByAppendingString:exe]];return;}
    _task.arguments=args;
    NSMutableDictionary* env=[NSProcessInfo.processInfo.environment mutableCopy];
    env[@"CAHOKIA_XNOISE_BASIS"]=[_work stringByAppendingPathComponent:@"Mountain/reference/basis.bin"];
    env[@"CAHOKIA_FLOW_BASIS"]=[root stringByAppendingPathComponent:@"flow/basis.bin"];
    _task.environment=env;
    if(_log){_task.standardOutput=_log;_task.standardError=_log;}
    NSString* label=labels[_step];
    self.progress([NSString stringWithFormat:@"%lu/7  %@",(unsigned long)_step+1,label]);
    __weak SeedRun* weak=self;
    _task.terminationHandler=^(NSTask* completed){
        dispatch_async(dispatch_get_main_queue(),^{
            SeedRun* self=weak;
            if(!self)return;
            if(self->_cancelled){[self finish:@"Cancelled"];return;}
            if(completed.terminationStatus){
                [self finish:[NSString stringWithFormat:@"%@ failed (%d)",label,completed.terminationStatus]];return;
            }
            self->_step++;
            [self next];
        });
    };
    if(![_task launchAndReturnError:&error])[self finish:error.localizedDescription];
}
@end
