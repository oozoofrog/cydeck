// Full indexed mesh in Y-down model space. Positive Z points at the viewer.
// All inspection presets move the camera. Never substitute a separate hand.
function figureStudy(data){
 const decode=(kind,s)=>new kind(Uint8Array.from(atob(s),c=>c.charCodeAt(0)).buffer)
 const src=decode(Float32Array,data.common.source),faces=decode(Uint32Array,data.common.index)
 const parts=decode(Uint8Array,data.common.parts), N=parts.length
 const cache=new Map()
 function mesh(key,bind){
  const id=key+bind
  if(cache.has(id))return cache.get(id)
  const opt=data.models[key],rows=decode(Uint32Array,opt.rows),values=decode(Float32Array,opt.coordinates)
  const P=new Float32Array(N*3),n=new Float32Array(P.length)
  for(let i=0,j=0;i<N;i++){
   const changed=rows[j]===i,v=changed?values:src,s=(changed?j++:i)*6+(bind?0:3)
   P[3*i]=v[s];P[3*i+1]=v[s+1];P[3*i+2]=v[s+2]
  }
  for(let k=0;k<faces.length;k+=3){
   const a=faces[k]*3,b=faces[k+1]*3,c=faces[k+2]*3
   const x=P[b]-P[a],y=P[b+1]-P[a+1],z=P[b+2]-P[a+2]
   const u=P[c]-P[a],v=P[c+1]-P[a+1],w=P[c+2]-P[a+2]
   for(let j=0;j<3;j++){
    const l=faces[k+j]*3
    n[l]+=z*v-y*w;n[l+1]+=x*w-z*u;n[l+2]+=y*u-x*v
   }
  }
  for(let i=0;i<n.length;i+=3){
   const r=1/(Math.sqrt(n[i]**2+n[i+1]**2+n[i+2]**2)||1)
   n[i]*=r;n[i+1]*=r;n[i+2]*=r
  }
  if(cache.size>=3)cache.delete(cache.keys().next().value)
  cache.set(id,{P,n})
  return {P,n}
 }
 const mix=(v,w,a,b)=>v.map((t,i)=>a*t+b*w[i])
 function draw(canvas,key,view,side='L',yaw=0,pitch=0,zoom=1){
  const {P,n}=mesh(key,view==='base')
  const W=canvas.width,H=canvas.height,ctx=canvas.getContext('2d')
  const obj=data.models[key][side]
  let [X,Y,Z]=[[1,0,0],[0,1,0],[0,0,1]],center=[0,96,0],width=80,height=196
  const app=view==='app'
  if(view==='pose'){center=[-2,97,8];width=80;height=181}
  if(view==='upper'){center=[-1,50,39];width=81;height=77}
  if(view==='arms'){center=[0,64,50];width=69;height=46}
  if(app){center=[0,61.5,0];width=84;height=108}
  if(['palm','back','edge','tip','oblique','front'].includes(view)){
   let [a,b,c]=obj.axes
   const neg=u=>u.map(t=>-t)
   center=mix(obj.frame[0],a,1,5);width=28;height=17
   if(view==='palm'||view==='oblique'){X=a;Y=b;Z=c}
   if(view==='back'){X=a;Y=neg(b);Z=neg(c)}
   if(view==='edge'){X=a;Y=neg(c);Z=b}
   if(view==='tip'){X=neg(c);Y=b;Z=a}
   if(view==='oblique')pitch+=side==='L'?45:-45
  }
  const t=yaw*Math.PI/180,s=pitch*Math.PI/180
  const x=mix(X,Z,Math.cos(t),-Math.sin(t)),z=mix(Z,X,Math.cos(t),Math.sin(t))
  X=x
  const up=Y
  Y=mix(up,z,Math.cos(s),-Math.sin(s))
  Z=mix(z,up,Math.cos(s),Math.sin(s))
  let scale=Math.min(W/width,H/height)*zoom
  if(view==='base'||view==='pose'){
   let mx=0,my=0
   for(let k=0;k<P.length;k+=3){
    const u=P[k]-center[0],v=P[k+1]-center[1],w=P[k+2]-center[2]
    mx=Math.max(mx,Math.abs(u*X[0]+v*X[1]+w*X[2]));my=Math.max(my,Math.abs(u*Y[0]+v*Y[1]+w*Y[2]))
   }
   scale=Math.min(scale,.46*zoom*W/mx,.46*zoom*H/my)
  }
  const v=new Float32Array(N*3),light=new Float32Array(N),edge=new Float32Array(N)
  for(let i=0;i<N;i++){
   const k=3*i,dx=P[k]-center[0],dy=P[k+1]-center[1],dz=P[k+2]-center[2]
   const depth=dx*Z[0]+dy*Z[1]+dz*Z[2],ratio=app?145/(170-depth):1
   v[k]=W/2+scale*ratio*(dx*X[0]+dy*X[1]+dz*X[2])
   v[k+1]=H/2+scale*((app?10:0)+ratio*(dx*Y[0]+dy*Y[1]+dz*Y[2]))
   v[k+2]=depth*scale
   const u=n[k]*X[0]+n[k+1]*X[1]+n[k+2]*X[2]
   const w=n[k]*Y[0]+n[k+1]*Y[1]+n[k+2]*Y[2]
   const r=n[k]*Z[0]+n[k+1]*Z[1]+n[k+2]*Z[2]
   const l=Math.max(0,-.47*u-.69*w+.55*r)
   light[i]=.18+.71*l+.13*Math.max(0,.65*u-.38*w+.27*r)+.13*Math.max(0,-.28*u-.4*w+.87*r)**14
   edge[i]=Math.max(0,1-Math.abs(r))**3*(.28+.48*Math.max(0,u))
  }
  const zbuf=new Float32Array(W*H).fill(-1e8),image=ctx.createImageData(W,H),pix=image.data
  const palette=[[162,174,202],[86,86,117],[218,198,191],[162,174,202],[162,174,202]]
  for(let i=0;i<pix.length;i+=4){pix[i]=2;pix[i+1]=3;pix[i+2]=7;pix[i+3]=255}
  for(let k=0;k<faces.length;k+=3){
   const i=faces[k],j=faces[k+1],h=faces[k+2],a=3*i,b=3*j,c=3*h
   const ax=v[a],ay=v[a+1],bx=v[b],by=v[b+1],cx=v[c],cy=v[c+1]
   const x0=Math.max(0,Math.ceil(Math.min(ax,bx,cx))),x1=Math.min(W-1,Math.floor(Math.max(ax,bx,cx)))
   if(x0>x1)continue
   const y0=Math.max(0,Math.ceil(Math.min(ay,by,cy))),y1=Math.min(H-1,Math.floor(Math.max(ay,by,cy)))
   if(y0>y1)continue
   const dx=bx-ax,dy=by-ay,ex=cx-ax,ey=cy-ay,det=dx*ey-dy*ex
   if(Math.abs(det)<1e-7)continue
   const color=palette[parts[i]],inv=1/det
   for(let y=y0;y<=y1;y++)for(let x=x0;x<=x1;x++){
    const p=((x-ax)*ey-(y-ay)*ex)*inv,q=((y-ay)*dx-(x-ax)*dy)*inv,r=1-p-q
    if(Math.min(p,q,r)<-1e-6)continue
    const z=r*v[a+2]+p*v[b+2]+q*v[c+2],t=y*W+x
    if(z<=zbuf[t])continue
    zbuf[t]=z
    const l=r*light[i]+p*light[j]+q*light[h],rim=r*edge[i]+p*edge[j]+q*edge[h]
    pix[t*4]=color[0]*l+rim*100;pix[t*4+1]=color[1]*l+rim*158;pix[t*4+2]=color[2]*l+rim*202+8
   }
  }
  // Local contact shading. The depth buffer includes all geometry, even at the wrist.
  const offsets=[]
  for(let i=0;i<16;i++){
   const a=i*Math.PI*.76393,r=Math.max(1,Math.min(W,H)*.024*((i+1)/16)**1.25)
   offsets.push([Math.round(r*Math.cos(a))+W*Math.round(r*Math.sin(a)),1/r])
  }
  for(let j=0;j<zbuf.length;j++){
   if(zbuf[j]<-1e7)continue
   let occlusion=0
   for(let k=0;k<offsets.length;k++){
    const f=offsets[k],w=(zbuf[j+f[0]]-zbuf[j])*f[1]
    if(w>.35&&w<12)occlusion+=Math.min(1,(w-.35)*.77)*Math.min(1,(12-w)/6)
   }
   const value=1-.045*occlusion
   for(let k=4*j;k<4*j+3;k++)pix[k]*=value
  }
  ctx.putImageData(image,0,0)
 }
 return draw
}
if(typeof module!=='undefined')module.exports=figureStudy

