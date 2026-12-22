{**********************************************************}
{                                                          }
{     D6 Studio                                            }
{                                                          }
{     Copyright (c) 2026 iznoguuud                         }
{     Licensed under the MIT License: see LICENSE.txt      }
{                                                          }
{**********************************************************}

unit ImageCollectionReg;

{ The design-time part of the image collection components: their place on the
  palette page *Win32* and their editors. Double-click a TImageCollection to
  add picture files (as one image at several sizes), import the images of an
  image list of the form, rename, describe or delete them. Double-click a
  TVirtualImageList to choose its ImageCollection and the images it holds, or
  set AutoFill for all of them. }

interface

procedure Register;

implementation

uses Windows, Messages, SysUtils, Classes, Graphics, Controls, Forms,
  StdCtrls, ExtCtrls, Dialogs, ImgList, DesignIntf, DesignEditors,
  BaseImageCollection, ImageCollection, VirtualImageList;

type
  TPickListForm = class(TForm)
  private
    FList: TListBox;
    FOK: TButton;
    FCancel: TButton;
    procedure OKClick(Sender: TObject);
    procedure CancelClick(Sender: TObject);
    procedure ListDblClick(Sender: TObject);
  public
    procedure Setup(const ATitle, APrompt: string; Names: TStrings);
    function SelectedIndex: Integer;
  end;

  TImageCollectionForm = class(TForm)
  private
    FCollection: TImageCollection;
    FDesigner: IDesigner;
    FUpdating: Boolean;
    FList: TListBox;
    FPreview: TPaintBox;
    FInfo: TLabel;
    FNameLabel: TLabel;
    FDescLabel: TLabel;
    FEdName: TEdit;
    FEdDesc: TEdit;
    FBtnAdd: TButton;
    FBtnImport: TButton;
    FBtnDelete: TButton;
    FBtnClose: TButton;
    FOpen: TOpenDialog;
    procedure Build;
    procedure RefreshList(SelectIndex: Integer);
    procedure UpdateDetails;
    procedure ApplyEdits;
    procedure SelectChanged(Sender: TObject);
    procedure PreviewPaint(Sender: TObject);
    procedure AddClick(Sender: TObject);
    procedure ImportClick(Sender: TObject);
    procedure DeleteClick(Sender: TObject);
    procedure CloseClick(Sender: TObject);
    procedure DoCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure NameExit(Sender: TObject);
    procedure DescExit(Sender: TObject);
  public
    procedure Setup(ACollection: TImageCollection; ADesigner: IDesigner);
  end;

  TVirtualImageListForm = class(TForm)
  private
    FVL: TVirtualImageList;
    FDesigner: IDesigner;
    FUpdating: Boolean;
    FCbCollection: TComboBox;
    FCbAutoFill: TCheckBox;
    FLbAvailable: TListBox;
    FLbItems: TListBox;
    FLbAvailTitle: TLabel;
    FLbItemsTitle: TLabel;
    FBtnAdd: TButton;
    FBtnAddAll: TButton;
    FBtnRemove: TButton;
    FBtnUp: TButton;
    FBtnDown: TButton;
    FChkDisabled: TCheckBox;
    FBtnClose: TButton;
    procedure Build;
    procedure RefreshCollections;
    procedure RefreshAvailable;
    procedure RefreshItems(SelectIndex: Integer);
    procedure UpdateButtons;
    procedure CollectionChanged(Sender: TObject);
    procedure AutoFillClick(Sender: TObject);
    procedure AddClick(Sender: TObject);
    procedure AddAllClick(Sender: TObject);
    procedure RemoveClick(Sender: TObject);
    procedure UpClick(Sender: TObject);
    procedure DownClick(Sender: TObject);
    procedure DisabledClick(Sender: TObject);
    procedure ItemsClick(Sender: TObject);
    procedure CloseClick(Sender: TObject);
  public
    procedure Setup(AVL: TVirtualImageList; ADesigner: IDesigner);
  end;

  TImageCollectionEditor = class(TComponentEditor)
  public
    procedure ExecuteVerb(Index: Integer); override;
    function GetVerb(Index: Integer): string; override;
    function GetVerbCount: Integer; override;
    procedure Edit; override;
  end;

  TVirtualImageListEditor = class(TComponentEditor)
  public
    procedure ExecuteVerb(Index: Integer); override;
    function GetVerb(Index: Integer): string; override;
    function GetVerbCount: Integer; override;
    procedure Edit; override;
  end;

function PickFromList(const ATitle, APrompt: string; Names: TStrings;
  out Index: Integer): Boolean;
var
  Form: TPickListForm;
begin
  Result := False;
  Index := -1;
  Form := TPickListForm.CreateNew(nil);
  try
    Form.Setup(ATitle, APrompt, Names);
    if Form.ShowModal = mrOk then
    begin
      Result := True;
      Index := Form.SelectedIndex;
    end;
  finally
    Form.Free;
  end;
end;

{ ---- TPickListForm ---- }

procedure TPickListForm.Setup(const ATitle, APrompt: string; Names: TStrings);
var
  Lbl: TLabel;
begin
  Caption := ATitle;
  BorderStyle := bsDialog;
  BorderIcons := [biSystemMenu];
  Position := poScreenCenter;
  ClientWidth := 330;
  ClientHeight := 300;
  Lbl := TLabel.Create(Self);
  Lbl.Parent := Self;
  Lbl.SetBounds(12, 10, 306, 20);
  Lbl.Caption := APrompt;
  FList := TListBox.Create(Self);
  FList.Parent := Self;
  FList.SetBounds(12, 34, 306, 214);
  FList.Items.Assign(Names);
  if FList.Items.Count > 0 then FList.ItemIndex := 0;
  FList.OnDblClick := ListDblClick;
  FOK := TButton.Create(Self);
  FOK.Parent := Self;
  FOK.SetBounds(156, 260, 82, 27);
  FOK.Caption := 'OK';
  FOK.Default := True;
  FOK.OnClick := OKClick;
  FCancel := TButton.Create(Self);
  FCancel.Parent := Self;
  FCancel.SetBounds(244, 260, 82, 27);
  FCancel.Caption := 'Cancel';
  FCancel.Cancel := True;
  FCancel.OnClick := CancelClick;
end;

procedure TPickListForm.OKClick(Sender: TObject);
begin
  if FList.ItemIndex >= 0 then
    ModalResult := mrOk;
end;

procedure TPickListForm.CancelClick(Sender: TObject);
begin
  ModalResult := mrCancel;
end;

procedure TPickListForm.ListDblClick(Sender: TObject);
begin
  if FList.ItemIndex >= 0 then
    ModalResult := mrOk;
end;

function TPickListForm.SelectedIndex: Integer;
begin
  Result := FList.ItemIndex;
end;

{ ---- TImageCollectionForm ---- }

procedure TImageCollectionForm.Setup(ACollection: TImageCollection;
  ADesigner: IDesigner);
begin
  FCollection := ACollection;
  FDesigner := ADesigner;
  Build;
  RefreshList(0);
end;

procedure TImageCollectionForm.Build;
begin
  Caption := 'Image Collection Editor';
  BorderStyle := bsDialog;
  BorderIcons := [biSystemMenu];
  Position := poScreenCenter;
  ClientWidth := 660;
  ClientHeight := 432;
  OnCloseQuery := DoCloseQuery;

  FList := TListBox.Create(Self);
  FList.Parent := Self;
  FList.SetBounds(12, 12, 240, 326);
  FList.OnClick := SelectChanged;

  FPreview := TPaintBox.Create(Self);
  FPreview.Parent := Self;
  FPreview.SetBounds(268, 12, 148, 132);
  FPreview.OnPaint := PreviewPaint;

  FInfo := TLabel.Create(Self);
  FInfo.Parent := Self;
  FInfo.SetBounds(428, 12, 220, 132);
  FInfo.AutoSize := False;
  FInfo.WordWrap := True;

  FNameLabel := TLabel.Create(Self);
  FNameLabel.Parent := Self;
  FNameLabel.SetBounds(268, 160, 36, 18);
  FNameLabel.Caption := 'Name:';
  FEdName := TEdit.Create(Self);
  FEdName.Parent := Self;
  FEdName.SetBounds(310, 156, 338, 22);
  FEdName.OnExit := NameExit;

  FDescLabel := TLabel.Create(Self);
  FDescLabel.Parent := Self;
  FDescLabel.SetBounds(268, 190, 64, 18);
  FDescLabel.Caption := 'Description:';
  FEdDesc := TEdit.Create(Self);
  FEdDesc.Parent := Self;
  FEdDesc.SetBounds(338, 186, 310, 22);
  FEdDesc.OnExit := DescExit;

  FBtnAdd := TButton.Create(Self);
  FBtnAdd.Parent := Self;
  FBtnAdd.SetBounds(12, 350, 112, 28);
  FBtnAdd.Caption := 'Add Files...';
  FBtnAdd.OnClick := AddClick;

  FBtnImport := TButton.Create(Self);
  FBtnImport.Parent := Self;
  FBtnImport.SetBounds(132, 350, 120, 28);
  FBtnImport.Caption := 'Import From...';
  FBtnImport.OnClick := ImportClick;

  FBtnDelete := TButton.Create(Self);
  FBtnDelete.Parent := Self;
  FBtnDelete.SetBounds(12, 390, 112, 28);
  FBtnDelete.Caption := 'Delete';
  FBtnDelete.OnClick := DeleteClick;

  FBtnClose := TButton.Create(Self);
  FBtnClose.Parent := Self;
  FBtnClose.SetBounds(548, 390, 100, 28);
  FBtnClose.Caption := 'Close';
  FBtnClose.OnClick := CloseClick;

  FOpen := TOpenDialog.Create(Self);
  FOpen.Filter := 'Image files (*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.tif;*.tiff;*.ico)|' +
    '*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.tif;*.tiff;*.ico|All files (*.*)|*.*';
  FOpen.Options := [ofAllowMultiSelect, ofFileMustExist, ofPathMustExist,
    ofHideReadOnly];
end;

procedure TImageCollectionForm.RefreshList(SelectIndex: Integer);
var
  I: Integer;
begin
  FUpdating := True;
  try
    FList.Items.BeginUpdate;
    try
      FList.Items.Clear;
      if FCollection <> nil then
        for I := 0 to FCollection.Images.Count - 1 do
          FList.Items.Add(FCollection.Images[I].Name);
    finally
      FList.Items.EndUpdate;
    end;
    if FList.Items.Count = 0 then
      FList.ItemIndex := -1
    else
    begin
      if SelectIndex < 0 then SelectIndex := 0;
      if SelectIndex >= FList.Items.Count then SelectIndex := FList.Items.Count - 1;
      FList.ItemIndex := SelectIndex;
    end;
  finally
    FUpdating := False;
  end;
  UpdateDetails;
end;

procedure TImageCollectionForm.UpdateDetails;
var
  I, Index: Integer;
  Item: TImageCollectionItem;
  S: string;
begin
  Index := FList.ItemIndex;
  if (FCollection = nil) or (Index < 0) then
  begin
    FInfo.Caption := '';
    FUpdating := True;
    try
      FEdName.Text := '';
      FEdDesc.Text := '';
    finally
      FUpdating := False;
    end;
    FEdName.Enabled := False;
    FEdDesc.Enabled := False;
    FBtnDelete.Enabled := False;
    FPreview.Invalidate;
    Exit;
  end;

  Item := FCollection.Images[Index];
  FUpdating := True;
  try
    FEdName.Text := Item.Name;
    FEdDesc.Text := Item.Description;
  finally
    FUpdating := False;
  end;
  FEdName.Enabled := True;
  FEdDesc.Enabled := True;
  FBtnDelete.Enabled := True;

  S := 'Name: ' + Item.Name + #13#10 + 'Sizes: ';
  if Item.SourceImages.Count = 0 then
    S := S + '(none)'
  else
    for I := 0 to Item.SourceImages.Count - 1 do
    begin
      if I > 0 then S := S + ', ';
      S := S + Format('%dx%d', [Item.SourceImages[I].Image.Width,
        Item.SourceImages[I].Image.Height]);
    end;
  if Item.Description <> '' then
    S := S + #13#10#13#10 + Item.Description;
  FInfo.Caption := S;
  FPreview.Invalidate;
end;

procedure TImageCollectionForm.ApplyEdits;
var
  Index: Integer;
  NewName, NewDesc: string;
  Item: TImageCollectionItem;
begin
  if FUpdating or (FCollection = nil) then Exit;
  Index := FList.ItemIndex;
  if (Index < 0) or (Index >= FCollection.Images.Count) then Exit;
  Item := FCollection.Images[Index];
  NewName := Trim(FEdName.Text);
  NewDesc := FEdDesc.Text;
  if NewName = '' then
  begin
    FUpdating := True;
    try
      FEdName.Text := Item.Name;
    finally
      FUpdating := False;
    end;
  end
  else if NewName <> Item.Name then
  begin
    if FCollection.GetIndexByName(NewName) >= 0 then
    begin
      MessageDlg('An image named "' + NewName + '" already exists.',
        mtWarning, [mbOK], 0);
      FUpdating := True;
      try
        FEdName.Text := Item.Name;
      finally
        FUpdating := False;
      end;
    end
    else
    begin
      Item.Name := NewName;
      FList.Items[Index] := NewName;
      if FDesigner <> nil then FDesigner.Modified;
    end;
  end;
  if NewDesc <> Item.Description then
  begin
    Item.Description := NewDesc;
    if FDesigner <> nil then FDesigner.Modified;
  end;
  UpdateDetails;
end;

procedure TImageCollectionForm.SelectChanged(Sender: TObject);
begin
  if FUpdating then Exit;
  UpdateDetails;
end;

procedure TImageCollectionForm.PreviewPaint(Sender: TObject);
var
  R: TRect;
  Index: Integer;
begin
  FPreview.Canvas.Brush.Color := clBtnFace;
  FPreview.Canvas.FillRect(FPreview.ClientRect);
  R := Rect(8, 8, FPreview.ClientWidth - 8, FPreview.ClientHeight - 8);
  FPreview.Canvas.Brush.Color := clWindow;
  FPreview.Canvas.FillRect(R);
  FPreview.Canvas.Brush.Style := bsClear;
  FPreview.Canvas.Pen.Color := clGray;
  FPreview.Canvas.Rectangle(R.Left - 1, R.Top - 1, R.Right + 1, R.Bottom + 1);
  if FCollection = nil then Exit;
  Index := FList.ItemIndex;
  if (Index >= 0) and (Index < FCollection.Count) then
    FCollection.Draw(FPreview.Canvas, R, Index, True)
  else
  begin
    FPreview.Canvas.Brush.Style := bsClear;
    FPreview.Canvas.Font.Color := clGray;
    FPreview.Canvas.TextRect(R, R.Left, (R.Top + R.Bottom) div 2 - 7,
      'No image');
  end;
  FPreview.Canvas.Brush.Style := bsSolid;
end;

procedure TImageCollectionForm.AddClick(Sender: TObject);
var
  Added: Integer;
begin
  if FCollection = nil then Exit;
  if not FOpen.Execute then Exit;
  Added := FCollection.Images.AddFiles(FOpen.Files);
  if Added > 0 then
  begin
    if FDesigner <> nil then FDesigner.Modified;
    RefreshList(FCollection.Images.Count - 1);
  end;
end;

procedure TImageCollectionForm.ImportClick(Sender: TObject);
var
  I, Picked, Count: Integer;
  Owner: TComponent;
  Cand: TCustomImageList;
  Cands: TList;
  Names: TStringList;
  L: TCustomImageList;
begin
  if FCollection = nil then Exit;
  Owner := FCollection.Owner;
  if Owner = nil then
  begin
    MessageDlg('The image collection is not on a form.', mtInformation, [mbOK], 0);
    Exit;
  end;
  Cands := TList.Create;
  Names := TStringList.Create;
  try
    for I := 0 to Owner.ComponentCount - 1 do
      if Owner.Components[I] is TCustomImageList then
      begin
        Cand := TCustomImageList(Owner.Components[I]);
        Cands.Add(Cand);
        if Cand.Name <> '' then
          Names.Add(Cand.Name)
        else
          Names.Add(Cand.ClassName);
      end;
    Count := Cands.Count;
    if Count = 0 then
    begin
      MessageDlg('There is no image list on the form.', mtInformation, [mbOK], 0);
      Exit;
    end;
    Picked := 0;
    if Count > 1 then
      if not PickFromList('Import From', 'Choose an image list:',
        Names, Picked) then Exit;
    if (Picked < 0) or (Picked >= Count) then Exit;
    L := TCustomImageList(Cands[Picked]);
    if FCollection.Count > 0 then
      if MessageDlg('Replace the images in the collection with those of ' +
        L.Name + '?', mtConfirmation, [mbYes, mbNo], 0) <> mrYes then Exit;
    FCollection.Assign(L);
    if FDesigner <> nil then FDesigner.Modified;
    RefreshList(0);
  finally
    Names.Free;
    Cands.Free;
  end;
end;

procedure TImageCollectionForm.DeleteClick(Sender: TObject);
var
  Index: Integer;
begin
  if FCollection = nil then Exit;
  Index := FList.ItemIndex;
  if (Index < 0) or (Index >= FCollection.Images.Count) then Exit;
  FCollection.Delete(Index);
  if FDesigner <> nil then FDesigner.Modified;
  if Index >= FCollection.Images.Count then
    Index := FCollection.Images.Count - 1;
  RefreshList(Index);
end;

procedure TImageCollectionForm.CloseClick(Sender: TObject);
begin
  ApplyEdits;
  ModalResult := mrOk;
end;

procedure TImageCollectionForm.DoCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  if CanClose then ApplyEdits;
end;

procedure TImageCollectionForm.NameExit(Sender: TObject);
begin
  ApplyEdits;
end;

procedure TImageCollectionForm.DescExit(Sender: TObject);
begin
  ApplyEdits;
end;

{ ---- TVirtualImageListForm ---- }

procedure TVirtualImageListForm.Setup(AVL: TVirtualImageList;
  ADesigner: IDesigner);
begin
  FVL := AVL;
  FDesigner := ADesigner;
  Build;
  RefreshCollections;
  RefreshAvailable;
  RefreshItems(0);
  FUpdating := True;
  try
    FCbAutoFill.Checked := FVL.AutoFill;
  finally
    FUpdating := False;
  end;
end;

procedure TVirtualImageListForm.Build;
begin
  Caption := 'Virtual Image List Editor';
  BorderStyle := bsDialog;
  BorderIcons := [biSystemMenu];
  Position := poScreenCenter;
  ClientWidth := 604;
  ClientHeight := 392;

  FLbAvailTitle := TLabel.Create(Self);
  FLbAvailTitle.Parent := Self;
  FLbAvailTitle.SetBounds(12, 42, 150, 18);
  FLbAvailTitle.Caption := 'Available images';
  FLbItemsTitle := TLabel.Create(Self);
  FLbItemsTitle.Parent := Self;
  FLbItemsTitle.SetBounds(332, 42, 150, 18);
  FLbItemsTitle.Caption := 'Images of the list';

  FCbCollection := TComboBox.Create(Self);
  FCbCollection.Parent := Self;
  FCbCollection.SetBounds(104, 8, 240, 22);
  FCbCollection.Style := csDropDownList;
  FCbCollection.OnChange := CollectionChanged;
  FUpdating := True;
  FCbCollection.Items.Add('(none)');
  FUpdating := False;

  FCbAutoFill := TCheckBox.Create(Self);
  FCbAutoFill.Parent := Self;
  FCbAutoFill.SetBounds(356, 10, 110, 20);
  FCbAutoFill.Caption := 'AutoFill';
  FCbAutoFill.OnClick := AutoFillClick;

  FLbAvailable := TListBox.Create(Self);
  FLbAvailable.Parent := Self;
  FLbAvailable.SetBounds(12, 62, 264, 278);

  FLbItems := TListBox.Create(Self);
  FLbItems.Parent := Self;
  FLbItems.SetBounds(332, 62, 264, 278);
  FLbItems.OnClick := ItemsClick;

  FBtnAdd := TButton.Create(Self);
  FBtnAdd.Parent := Self;
  FBtnAdd.SetBounds(282, 62, 42, 28);
  FBtnAdd.Caption := '>';
  FBtnAdd.OnClick := AddClick;
  FBtnAddAll := TButton.Create(Self);
  FBtnAddAll.Parent := Self;
  FBtnAddAll.SetBounds(282, 94, 42, 28);
  FBtnAddAll.Caption := '>>';
  FBtnAddAll.OnClick := AddAllClick;
  FBtnRemove := TButton.Create(Self);
  FBtnRemove.Parent := Self;
  FBtnRemove.SetBounds(282, 132, 42, 28);
  FBtnRemove.Caption := '<';
  FBtnRemove.OnClick := RemoveClick;
  FBtnUp := TButton.Create(Self);
  FBtnUp.Parent := Self;
  FBtnUp.SetBounds(282, 178, 42, 28);
  FBtnUp.Caption := 'Up';
  FBtnUp.OnClick := UpClick;
  FBtnDown := TButton.Create(Self);
  FBtnDown.Parent := Self;
  FBtnDown.SetBounds(282, 210, 42, 28);
  FBtnDown.Caption := 'Dn';
  FBtnDown.OnClick := DownClick;

  FChkDisabled := TCheckBox.Create(Self);
  FChkDisabled.Parent := Self;
  FChkDisabled.SetBounds(332, 350, 120, 20);
  FChkDisabled.Caption := 'Disabled';
  FChkDisabled.OnClick := DisabledClick;

  FBtnClose := TButton.Create(Self);
  FBtnClose.Parent := Self;
  FBtnClose.SetBounds(508, 350, 88, 28);
  FBtnClose.Caption := 'Close';
  FBtnClose.OnClick := CloseClick;
end;

procedure TVirtualImageListForm.RefreshCollections;
var
  I, Sel: Integer;
  C: TComponent;
begin
  FUpdating := True;
  try
    FCbCollection.Items.BeginUpdate;
    try
      FCbCollection.Items.Clear;
      FCbCollection.Items.AddObject('(none)', nil);
      Sel := 0;
      if FVL.Owner <> nil then
        for I := 0 to FVL.Owner.ComponentCount - 1 do
        begin
          C := FVL.Owner.Components[I];
          if C is TCustomImageCollection then
          begin
            if C.Name <> '' then
              FCbCollection.Items.AddObject(C.Name, C)
            else
              FCbCollection.Items.AddObject(C.ClassName, C);
            if C = FVL.ImageCollection then
              Sel := FCbCollection.Items.Count - 1;
          end;
        end;
      if (FVL.ImageCollection <> nil) and
        (FCbCollection.Items.IndexOfObject(FVL.ImageCollection) < 0) then
      begin
        if FVL.ImageCollection.Name <> '' then
          FCbCollection.Items.AddObject(FVL.ImageCollection.Name, FVL.ImageCollection)
        else
          FCbCollection.Items.AddObject(FVL.ImageCollection.ClassName, FVL.ImageCollection);
        Sel := FCbCollection.Items.Count - 1;
      end;
      FCbCollection.ItemIndex := Sel;
    finally
      FCbCollection.Items.EndUpdate;
    end;
  finally
    FUpdating := False;
  end;
end;

procedure TVirtualImageListForm.RefreshAvailable;
var
  I: Integer;
  Coll: TCustomImageCollection;
begin
  FLbAvailable.Items.BeginUpdate;
  try
    FLbAvailable.Items.Clear;
    Coll := FVL.ImageCollection;
    if Coll <> nil then
      for I := 0 to Coll.Count - 1 do
        FLbAvailable.Items.Add(Coll.GetNameByIndex(I));
  finally
    FLbAvailable.Items.EndUpdate;
  end;
end;

procedure TVirtualImageListForm.RefreshItems(SelectIndex: Integer);
var
  I: Integer;
  S: string;
begin
  FUpdating := True;
  try
    FLbItems.Items.BeginUpdate;
    try
      FLbItems.Items.Clear;
      for I := 0 to FVL.Images.Count - 1 do
      begin
        S := FVL.Images[I].Name;
        if S = '' then S := FVL.Images[I].CollectionName;
        if FVL.Images[I].Disabled then S := S + ' (disabled)';
        FLbItems.Items.Add(S);
      end;
    finally
      FLbItems.Items.EndUpdate;
    end;
    if FLbItems.Items.Count = 0 then
      FLbItems.ItemIndex := -1
    else
    begin
      if SelectIndex < 0 then SelectIndex := 0;
      if SelectIndex >= FLbItems.Items.Count then
        SelectIndex := FLbItems.Items.Count - 1;
      FLbItems.ItemIndex := SelectIndex;
    end;
    if FLbItems.ItemIndex >= 0 then
      FChkDisabled.Checked := FVL.Images[FLbItems.ItemIndex].Disabled
    else
      FChkDisabled.Checked := False;
  finally
    FUpdating := False;
  end;
  UpdateButtons;
  FLbItems.Invalidate;
end;

procedure TVirtualImageListForm.UpdateButtons;
var
  CanEdit: Boolean;
  Idx: Integer;
begin
  CanEdit := (not FVL.AutoFill) and (FVL.ImageCollection <> nil);
  FCbAutoFill.Checked := FVL.AutoFill;
  Idx := FLbItems.ItemIndex;
  FBtnAdd.Enabled := CanEdit and (FLbAvailable.ItemIndex >= 0);
  FBtnAddAll.Enabled := CanEdit and (FLbAvailable.Items.Count > 0);
  FBtnRemove.Enabled := CanEdit and (Idx >= 0);
  FBtnUp.Enabled := CanEdit and (Idx > 0);
  FBtnDown.Enabled := CanEdit and (Idx >= 0) and (Idx < FLbItems.Items.Count - 1);
  FChkDisabled.Enabled := (Idx >= 0);
end;

procedure TVirtualImageListForm.CollectionChanged(Sender: TObject);
var
  Coll: TCustomImageCollection;
begin
  if FUpdating then Exit;
  Coll := nil;
  if FCbCollection.ItemIndex > 0 then
    Coll := TCustomImageCollection(FCbCollection.Items.Objects[FCbCollection.ItemIndex]);
  if FVL.ImageCollection <> Coll then
  begin
    FVL.ImageCollection := Coll;
    if FDesigner <> nil then FDesigner.Modified;
  end;
  RefreshAvailable;
  RefreshItems(0);
end;

procedure TVirtualImageListForm.AutoFillClick(Sender: TObject);
begin
  if FUpdating then Exit;
  if FVL.AutoFill <> FCbAutoFill.Checked then
  begin
    FVL.AutoFill := FCbAutoFill.Checked;
    if FDesigner <> nil then FDesigner.Modified;
  end;
  RefreshItems(0);
end;

procedure TVirtualImageListForm.AddClick(Sender: TObject);
var
  I: Integer;
  N: string;
begin
  if FVL.AutoFill or (FVL.ImageCollection = nil) then Exit;
  for I := 0 to FLbAvailable.Items.Count - 1 do
    if FLbAvailable.Selected[I] then
    begin
      N := FLbAvailable.Items[I];
      if FVL.GetIndexByName(N) < 0 then
        FVL.Add('', N);
    end;
  if FDesigner <> nil then FDesigner.Modified;
  RefreshItems(FVL.Images.Count - 1);
end;

procedure TVirtualImageListForm.AddAllClick(Sender: TObject);
var
  I: Integer;
  N: string;
begin
  if FVL.AutoFill or (FVL.ImageCollection = nil) then Exit;
  for I := 0 to FLbAvailable.Items.Count - 1 do
  begin
    N := FLbAvailable.Items[I];
    if FVL.GetIndexByName(N) < 0 then
      FVL.Add('', N);
  end;
  if FDesigner <> nil then FDesigner.Modified;
  RefreshItems(0);
end;

procedure TVirtualImageListForm.RemoveClick(Sender: TObject);
var
  Idx: Integer;
begin
  if FVL.AutoFill then Exit;
  Idx := FLbItems.ItemIndex;
  if Idx < 0 then Exit;
  FVL.Delete(Idx);
  if FDesigner <> nil then FDesigner.Modified;
  if Idx >= FVL.Images.Count then Idx := FVL.Images.Count - 1;
  RefreshItems(Idx);
end;

procedure TVirtualImageListForm.UpClick(Sender: TObject);
var
  Idx: Integer;
begin
  if FVL.AutoFill then Exit;
  Idx := FLbItems.ItemIndex;
  if Idx <= 0 then Exit;
  FVL.Images[Idx].Index := Idx - 1;
  if FDesigner <> nil then FDesigner.Modified;
  RefreshItems(Idx - 1);
end;

procedure TVirtualImageListForm.DownClick(Sender: TObject);
var
  Idx: Integer;
begin
  if FVL.AutoFill then Exit;
  Idx := FLbItems.ItemIndex;
  if (Idx < 0) or (Idx >= FVL.Images.Count - 1) then Exit;
  FVL.Images[Idx].Index := Idx + 1;
  if FDesigner <> nil then FDesigner.Modified;
  RefreshItems(Idx + 1);
end;

procedure TVirtualImageListForm.DisabledClick(Sender: TObject);
var
  Idx: Integer;
begin
  if FUpdating then Exit;
  Idx := FLbItems.ItemIndex;
  if Idx < 0 then Exit;
  if FVL.Images[Idx].Disabled <> FChkDisabled.Checked then
  begin
    FVL.Images[Idx].Disabled := FChkDisabled.Checked;
    if FDesigner <> nil then FDesigner.Modified;
  end;
  RefreshItems(Idx);
end;

procedure TVirtualImageListForm.ItemsClick(Sender: TObject);
begin
  if FUpdating then Exit;
  FUpdating := True;
  try
    if FLbItems.ItemIndex >= 0 then
      FChkDisabled.Checked := FVL.Images[FLbItems.ItemIndex].Disabled
    else
      FChkDisabled.Checked := False;
  finally
    FUpdating := False;
  end;
  UpdateButtons;
end;

procedure TVirtualImageListForm.CloseClick(Sender: TObject);
begin
  ModalResult := mrOk;
end;

{ ---- component editors ---- }

procedure TImageCollectionEditor.ExecuteVerb(Index: Integer);
begin
  if Index = 0 then Edit;
end;

function TImageCollectionEditor.GetVerb(Index: Integer): string;
begin
  if Index = 0 then Result := 'Edit...' else Result := '';
end;

function TImageCollectionEditor.GetVerbCount: Integer;
begin
  Result := 1;
end;

procedure TImageCollectionEditor.Edit;
var
  Form: TImageCollectionForm;
begin
  if not (Component is TImageCollection) then Exit;
  Form := TImageCollectionForm.CreateNew(nil);
  try
    Form.Setup(TImageCollection(Component), Designer);
    Form.ShowModal;
  finally
    Form.Free;
  end;
end;

procedure TVirtualImageListEditor.ExecuteVerb(Index: Integer);
begin
  if Index = 0 then Edit;
end;

function TVirtualImageListEditor.GetVerb(Index: Integer): string;
begin
  if Index = 0 then Result := 'Edit...' else Result := '';
end;

function TVirtualImageListEditor.GetVerbCount: Integer;
begin
  Result := 1;
end;

procedure TVirtualImageListEditor.Edit;
var
  Form: TVirtualImageListForm;
begin
  if not (Component is TVirtualImageList) then Exit;
  Form := TVirtualImageListForm.CreateNew(nil);
  try
    Form.Setup(TVirtualImageList(Component), Designer);
    Form.ShowModal;
  finally
    Form.Free;
  end;
end;

procedure Register;
begin
  RegisterComponents('Win32', [TImageCollection, TVirtualImageList]);
  RegisterComponentEditor(TImageCollection, TImageCollectionEditor);
  RegisterComponentEditor(TVirtualImageList, TVirtualImageListEditor);
end;

end.
